// SPDX-License-Identifier: GPL-2.0-or-later
import { useEffect, useState } from 'react'
import { MainWindow, type MainWindowView, type PrinterSettings } from './bridge/MainWindow'
import { connected, useView } from './useView'

const initial: MainWindowView = {
  driver: { daemonRunning: false, printerRegistered: false, settingsSupported: false },
  failed: false,
}

// The window's page: the driver on this Mac, and the printer's settings. Deliberately plain: the design comes later.
export function Page() {
  const view = useView(MainWindow, initial)
  const busy = view.activity !== undefined

  return (
    <main>
      <h1>Sister HL2030</h1>
      <Driver view={view} busy={busy} />
      {view.settings && <Settings saved={view.settings} busy={busy} />}
      {view.activity && <p className="activity">{view.activity}</p>}
      {view.message && <p className={view.failed ? 'error' : 'note'}>{view.message}</p>}
    </main>
  )
}

/** Where the driver stands, and what to do when it isn't ready for the settings. */
function Driver({ view, busy }: { view: MainWindowView; busy: boolean }) {
  const { driver } = view

  return (
    <section>
      <h2>Driver</h2>
      <dl>
        <dt>Installed</dt>
        <dd>{driver.installedVersion ?? 'No'}</dd>
        <dt>Running</dt>
        <dd>{driver.daemonRunning ? 'Yes' : 'No'}</dd>
        <dt>Printer</dt>
        <dd>{driver.printerRegistered ? 'Found' : 'Not found'}</dd>
      </dl>
      {busy ? null : <Advice view={view} />}
      <div className="buttons">
        <button disabled={busy} onClick={() => connected && MainWindow.refresh()}>
          Refresh
        </button>
      </div>
    </section>
  )
}

/** One line on what's missing, if anything is. */
function Advice({ view }: { view: MainWindowView }) {
  const { driver } = view
  if (driver.installedVersion === undefined) {
    return <p className="note">The driver isn't installed. Install it with InstallSisterDrivers.pkg.</p>
  }
  if (!driver.daemonRunning) {
    return <p className="note">The driver is installed but isn't running. Restart the Mac, or install it again.</p>
  }
  if (!driver.printerRegistered) {
    return <p className="note">Connect the HL-2030 by USB, then install InstallSisterDrivers.pkg again.</p>
  }
  if (!driver.settingsSupported) {
    return <p className="note">The installed driver is older than these settings. Update it to change them.</p>
  }
  return null
}

/** The printer's settings, edited here and stored with Apply. */
function Settings({ saved, busy }: { saved: PrinterSettings; busy: boolean }) {
  const [settings, setSettings] = useState(saved)
  // Whenever Swift reads the settings again, start from what the printer has.
  useEffect(() => setSettings(saved), [saved])
  const change = (part: Partial<PrinterSettings>) => setSettings({ ...settings, ...part })
  const changed = JSON.stringify(settings) !== JSON.stringify(saved)
  // The midpoint has to stay below the maximum: moving the maximum under it carries it down.
  const setMaximum = (inkMaximum: number) =>
    change({ inkMaximum, inkMidpoint: Math.min(settings.inkMidpoint, Math.max(1, inkMaximum - 1)) })

  return (
    <section>
      <h2>Settings</h2>

      <fieldset>
        <legend>Print style</legend>
        <label>
          <input
            type="radio"
            name="style"
            checked={settings.style === 'pencil'}
            onChange={() => change({ style: 'pencil' })}
          />
          Atkinson: dots scattered one by one, soft like pencil shading
        </label>
        <label>
          <input
            type="radio"
            name="style"
            checked={settings.style === 'newspaper'}
            onChange={() => change({ style: 'newspaper' })}
          />
          Newspaper: dots grouped into a crisp grid
        </label>
      </fieldset>

      <fieldset>
        <legend>Toner save</legend>
        <label>
          <input
            type="checkbox"
            checked={settings.tonerSaveDraft}
            onChange={(e) => change({ tonerSaveDraft: e.target.checked })}
          />
          Draft
        </label>
        <label>
          <input
            type="checkbox"
            checked={settings.tonerSaveNormal}
            onChange={(e) => change({ tonerSaveNormal: e.target.checked })}
          />
          Normal
        </label>
        <label>
          <input
            type="checkbox"
            checked={settings.tonerSaveFine}
            onChange={(e) => change({ tonerSaveFine: e.target.checked })}
          />
          Fine
        </label>
      </fieldset>

      <fieldset>
        <legend>Ink</legend>
        <p className="hint">White always gets none. Choose how much mid-grey and black ask for.</p>
        <label>
          Mid-grey: {settings.inkMidpoint} %
          <input
            type="range"
            min={1}
            max={Math.max(1, settings.inkMaximum - 1)}
            value={settings.inkMidpoint}
            onChange={(e) => change({ inkMidpoint: Number(e.target.value) })}
          />
        </label>
        <label>
          Black: {settings.inkMaximum} %
          <input
            type="range"
            min={2}
            max={100}
            value={settings.inkMaximum}
            onChange={(e) => setMaximum(Number(e.target.value))}
          />
        </label>
      </fieldset>

      <div className="buttons">
        <button disabled={busy || !changed} onClick={() => connected && MainWindow.apply(settings)}>
          Apply
        </button>
        <button disabled={busy || !changed} onClick={() => setSettings(saved)}>
          Revert
        </button>
      </div>
    </section>
  )
}
