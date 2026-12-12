// SPDX-License-Identifier: GPL-2.0-or-later
import { useEffect, useMemo, useRef, useState, type CSSProperties, type ReactNode } from 'react'
import thumbDown from './assets/thumb-down.svg?raw'
import thumbUp from './assets/thumb-up.svg?raw'
import warning from './assets/warning.svg?raw'
import {
  MainWindow,
  type AirPrintStatus,
  type DitheringSize,
  type DitheringStyle,
  type DriverState,
  type MainWindowView,
  type PrinterSettings,
  type Supply,
  type UpdateStatus,
} from './bridge/MainWindow'
import { connected, useView } from './useView'

const initial: MainWindowView = {
  driver: { daemonRunning: false, printerRegistered: false, settingsSupported: false },
  styles: [],
  dithering: [],
  supplies: [],
  airPrint: { visibility: 'unknown' },
  update: { asking: false, enabled: false, checking: false },
  failed: false,
}

/** How the app's encoder describes a style; a keyword it doesn't know is shown as it is, without a size. */
function describe(dithering: readonly DitheringStyle[], style: string): DitheringStyle {
  return (
    dithering.find((entry) => entry.style === style) ?? {
      style,
      title: style.charAt(0).toUpperCase() + style.slice(1),
      recommended: false,
    }
  )
}

/** The star that marks what the driver recommends: its default style, and that style's calibrated size. */
const recommendedMark = '\u2b51'

/** A style's name as the page shows it, starred if the driver recommends it: "Sunflower ⭑". */
const titleOf = (style: DitheringStyle) => (style.recommended ? `${style.title} ${recommendedMark}` : style.title)

/** The size a style dithers at in `settings`, or 0 for a style without a size setting. */
const sizeOf = (style: DitheringStyle, settings: PrinterSettings) =>
  style.size ? (settings.sizes[style.size.attribute] ?? style.size.calibrated) : 0

/** A size in a few words, as the encoder puts it, starred if the driver recommends it: "6 (100 lpi) ⭑". */
const describeSize = (size: DitheringSize, value: number) => {
  const text = size.descriptions[size.values.indexOf(value)] ?? String(value)
  return value === size.recommended ? `${text} ${recommendedMark}` : text
}

/**
 * The samples drawn so far, by style and size: going back to a size, or to a style, shows it at once. Swift draws
 * each with the driver's encoder when it is first asked for.
 */
const sampleCache = new Map<string, string>()

/** The driver's own ink curve, a straight line: what Reset goes back to. */
const inkDefaults = { inkMidPoint: 50, inkSaturationPoint: 100 }

/** The ink sliders' resolution, in percent. The driver keeps tenths; the sliders move in halves. */
const inkStep = 0.5
/** A value on the ink sliders' steps. */
const toInkStep = (value: number) => Math.round(value / inkStep) * inkStep
/** An ink level as people read it, always to a tenth: "50.0 %", "52.5 %". */
const inkLabel = (value: number) => `${value.toFixed(1)} %`

/** The sections of the sidebar. */
type Section = 'status' | 'style' | 'toner' | 'ink' | 'airprint' | 'app'

/** Changes some of the settings being edited. */
type Change = (part: Partial<PrinterSettings>) => void

// The whole window, title bar included: it has no frame, so the page draws it. The toolbar and the sidebar are marked
// data-be-drag, which moves the window; their buttons keep their clicks.
export function Page() {
  const view = useView(MainWindow, initial)
  const [section, setSection] = useState<Section>('status')
  // The printer's settings, as one object for as long as what they say stays the same. Swift tells the whole view on
  // every change, with new settings each time, even when only the activity or the message changed: "Saving the
  // settings…" comes with the old ones, and editing from those would show the old values until the printer answered.
  const savedJSON = JSON.stringify(view.settings)
  const saved = useMemo<PrinterSettings | undefined>(
    () => (savedJSON === undefined ? undefined : JSON.parse(savedJSON)),
    [savedJSON],
  )
  const [draft, setDraft] = useState<PrinterSettings | undefined>(saved)
  // Whenever the printer's settings change, edit from what it has.
  useEffect(() => setDraft(saved), [saved])

  const busy = view.activity !== undefined
  const changed = draft !== undefined && JSON.stringify(draft) !== savedJSON
  // A name Bonjour won't take can't be saved; the AirPrint section says why.
  const savable = changed && !(draft.airPrint && airPrintNameTooLong(draft.airPrintName))
  const change: Change = (part) => draft && setDraft({ ...draft, ...part })
  const save = () => draft && connected && MainWindow.apply(draft)
  // The calibration page waits for the user to confirm it.
  const [confirmingPrint, setConfirmingPrint] = useState(false)
  const print = () => {
    setConfirmingPrint(false)
    if (draft && connected) MainWindow.printCalibrationPage(draft)
  }
  const failure = view.failed ? view.message : undefined

  return (
    <div className="app soho-window soho-ui">
      <header className="soho-toolbar" data-be-drag>
        <div className="lights" aria-label="Window">
          <button type="button" aria-label="Close" title="Close" onClick={() => connected && MainWindow.closeWindow()} />
          <button type="button" aria-label="Minimize" title="Minimize" onClick={() => connected && MainWindow.minimizeWindow()} />
          {/* The window has a fixed size, so it has nothing to zoom to: its third light is only drawn. */}
          <span aria-hidden="true" />
        </div>
        <span className="soho-toolbar__title">Sister HL2030</span>
        {busy && (
          <span className="soho-spinner soho-spinner--highlight" role="status">
            <span className="soho-spinner__label">{view.activity}</span>
          </span>
        )}
        <button
          type="button"
          className="soho-btn soho-btn--quiet"
          disabled={busy || !changed}
          onClick={() => setDraft(saved)}
        >
          Revert
        </button>
        <button type="button" className="soho-btn soho-btn--primary" disabled={busy || !savable} onClick={save}>
          Save
        </button>
      </header>

      <nav className="soho-sidebar" data-be-drag>
        <div className="soho-sidebar__group">
          <div className="soho-sidebar__heading">Printer</div>
          <Item section="status" current={section} onSelect={setSection}>
            Status
          </Item>
        </div>
        <div className="soho-sidebar__group">
          <div className="soho-sidebar__heading">Settings</div>
          <Item section="style" current={section} onSelect={setSection}>
            Dithering
          </Item>
          <Item section="toner" current={section} onSelect={setSection}>
            Toner Save
          </Item>
          <Item section="ink" current={section} onSelect={setSection}>
            Ink Levels
          </Item>
          <Item section="airprint" current={section} onSelect={setSection}>
            AirPrint
          </Item>
        </div>
        <div className="soho-sidebar__group">
          <div className="soho-sidebar__heading">App</div>
          <Item section="app" current={section} onSelect={setSection}>
            Settings
          </Item>
        </div>
      </nav>

      <main className="soho-content">
        {section === 'status' && <Status view={view} busy={busy} />}
        {section === 'app' && <AppSettings update={view.update} />}
        {section !== 'status' && section !== 'app' && !draft && <Unavailable driver={view.driver} busy={busy} />}
        {section === 'style' && draft && <Style view={view} settings={draft} change={change} />}
        {section === 'toner' && draft && <Toner settings={draft} change={change} />}
        {section === 'ink' && draft && (
          <Ink
            settings={draft}
            change={change}
            canPrint={!busy && connected && view.driver.printerRegistered}
            onPrint={() => setConfirmingPrint(true)}
          />
        )}
        {section === 'airprint' && draft && <AirPrint status={view.airPrint} settings={draft} change={change} />}
      </main>

      {draft && (
        <Dialog
          open={confirmingPrint}
          title="Confirm Printing"
          onCancel={() => setConfirmingPrint(false)}
          actions={
            <>
              <button type="button" className="soho-btn" onClick={() => setConfirmingPrint(false)}>
                Cancel
              </button>
              <button type="button" className="soho-btn soho-btn--primary" onClick={print}>
                Print
              </button>
            </>
          }
        >
          <CalibrationSummary settings={draft} saved={saved} dithering={view.dithering} />
        </Dialog>
      )}
      {/* Asked once, the first time the app opens; the Settings page changes the answer. Escape is a no. */}
      <Dialog
        open={view.update.asking && failure === undefined}
        title="Check for Updates?"
        onCancel={() => connected && MainWindow.setUpdateChecks(false)}
        actions={
          <>
            <button
              type="button"
              className="soho-btn"
              onClick={() => connected && MainWindow.setUpdateChecks(false)}
            >
              Don’t Check
            </button>
            <button
              type="button"
              className="soho-btn soho-btn--primary"
              onClick={() => connected && MainWindow.setUpdateChecks(true)}
            >
              Check Automatically
            </button>
          </>
        }
      >
        <p>
          Should Sister HL2030 check GitHub for new versions of the driver? It looks at most once a day, when the app
          opens, and sends nothing about you or your printer.
        </p>
        <p className="dialog__note">You can change this later in Settings.</p>
      </Dialog>
      <Dialog
        open={failure !== undefined}
        onCancel={() => connected && MainWindow.dismissMessage()}
        actions={
          <button
            type="button"
            className="soho-btn soho-btn--primary"
            onClick={() => connected && MainWindow.dismissMessage()}
          >
            OK
          </button>
        }
      >
        <p className="failure">{failure}</p>
      </Dialog>
    </div>
  )
}

/**
 * A dialog over the whole window: a sheet of paper, modal, closed by its buttons or by Escape, which cancels it.
 * The design system has no dialog of its own, so this is its Sheet with its buttons.
 */
function Dialog({
  open,
  title,
  onCancel,
  actions,
  children,
}: {
  open: boolean
  title?: string
  onCancel: () => void
  actions: ReactNode
  children: ReactNode
}) {
  const ref = useRef<HTMLDialogElement>(null)
  useEffect(() => {
    const dialog = ref.current
    if (!dialog) return
    if (open && !dialog.open) dialog.showModal()
    if (!open && dialog.open) dialog.close()
  }, [open])
  return (
    <dialog
      ref={ref}
      className="dialog soho-sheet"
      onCancel={(event) => {
        // Escape: the page decides whether the dialog goes, as its Cancel button would.
        event.preventDefault()
        onCancel()
      }}
    >
      {title && <h2 className="dialog__title doc-heading">{title}</h2>}
      <div className="dialog__body">{children}</div>
      <div className="dialog__actions">{actions}</div>
    </dialog>
  )
}

/**
 * What the calibration page is for, and what it prints with: the dithering and Normal's toner saving, which change
 * how an ink level looks. Not the ink levels, which the page is there to choose.
 */
function CalibrationSummary({
  settings,
  saved,
  dithering,
}: {
  settings: PrinterSettings
  saved?: PrinterSettings
  dithering: readonly DitheringStyle[]
}) {
  const style = describe(dithering, settings.style)
  const unsaved =
    saved !== undefined &&
    (settings.style !== saved.style ||
      settings.tonerSaveNormal !== saved.tonerSaveNormal ||
      sizeOf(style, settings) !== sizeOf(style, saved))
  return (
    <>
      <p>
        A page of squares will be printed so you can determine which ink level corresponds to which level of
        darkness.
      </p>
      <dl className="facts">
        <dt>Algorithm</dt>
        <dd>{titleOf(style)}</dd>
        {style.size && (
          <>
            <dt>{style.size.title}</dt>
            <dd>{describeSize(style.size, sizeOf(style, settings))}</dd>
          </>
        )}
        <dt>Toner Save</dt>
        <dd>{settings.tonerSaveNormal ? 'On' : 'Off'}</dd>
      </dl>
      {unsaved && <p className="dialog__note">These settings aren't saved: they print on this page only.</p>}
    </>
  )
}

/** One entry of the sidebar. */
function Item({
  section,
  current,
  onSelect,
  children,
}: {
  section: Section
  current: Section
  onSelect: (section: Section) => void
  children: string
}) {
  return (
    <button
      type="button"
      className="soho-sidebar__item"
      aria-current={section === current ? 'page' : undefined}
      onClick={() => onSelect(section)}
    >
      <span>{children}</span>
    </button>
  )
}

/** What's missing for the settings, in a few words, or nothing when all is well. */
function advice(driver: DriverState): string | undefined {
  if (driver.installedVersion === undefined) return 'Install InstallSisterDrivers.pkg first!'
  if (!driver.daemonRunning) return 'Driver not running: restart the Mac.'
  if (!driver.printerRegistered) return 'Plug the HL-2030 in by USB, then reinstall.'
  if (!driver.settingsSupported) return 'Update the driver to change these.'
  return undefined
}

/** The driver on this Mac, and the toner and drum. */
function Status({ view, busy }: { view: MainWindowView; busy: boolean }) {
  const { driver } = view
  const note = busy ? undefined : advice(driver)

  return (
    <section>
      <h1 className="doc-heading">Status</h1>
      <dl className="facts">
        <dt>Driver</dt>
        <dd>
          {driver.installedVersion ?? 'Not installed'}
          {view.update.available && <UpdateLink update={view.update} />}
        </dd>
        <dt>Service</dt>
        <dd>{driver.daemonRunning ? 'Running' : 'Not running'}</dd>
        <dt>Printer</dt>
        <dd>{driver.printerRegistered ? 'Connected' : 'Not found'}</dd>
      </dl>
      <div className="supplies">
        {view.supplies.map((supply) =>
          /toner/i.test(supply.name) ? (
            <TonerVerdict key={supply.name} supply={supply} />
          ) : (
            <SupplyCalendar key={supply.name} supply={supply} />
          ),
        )}
        <button type="button" className="soho-btn" disabled={busy} onClick={() => connected && MainWindow.refresh()}>
          Refresh
        </button>
      </div>
      {note && <div className="advice soho-postit soho-postit--small">{note}</div>}
    </section>
  )
}

/**
 * The toner as a sign: a thumb up when OK, a warning triangle when low, a thumb down in red pen when empty. Its
 * sensor only knows those three, which the driver reports as 100, 15 and 0, so a percentage would claim a precision
 * it doesn't have.
 */
function TonerVerdict({ supply }: { supply: Supply }) {
  const state = supply.level > 15 ? 'ok' : supply.level > 0 ? 'low' : 'empty'
  const { word, sign } = {
    ok: { word: 'OK', sign: thumbUp },
    low: { word: 'Low', sign: warning },
    empty: { word: 'Empty', sign: thumbDown },
  }[state]
  return (
    <div className={`verdict verdict--${state}`} role="img" aria-label={`${supply.name}: ${word}`}>
      <span className="verdict__hand" aria-hidden="true" dangerouslySetInnerHTML={{ __html: sign }} />
      <span className="soho-percent__label">{supply.name}</span>
      <span className="soho-percent__value">
        {state === 'low' ? <mark className="soho-hl">{word}</mark> : word}
      </span>
    </div>
  )
}

/** A supply as a page of the desk calendar: red when it asks for action. */
function SupplyCalendar({ supply }: { supply: Supply }) {
  return (
    <div
      className={`soho-percent${supply.level <= 15 ? ' soho-percent--red' : ''}`}
      style={{ '--percent': supply.level } as CSSProperties}
      role="progressbar"
      aria-valuemin={0}
      aria-valuemax={100}
      aria-valuenow={supply.level}
      aria-label={supply.name}
    >
      <div className="soho-percent__grid" aria-hidden="true">
        {Array.from({ length: 20 }, (_, i) => (
          <i key={i} />
        ))}
      </div>
      <span className="soho-percent__label">{supply.name}</span>
      <span className="soho-percent__value">{supply.level} %</span>
    </div>
  )
}

/** A new driver release, with a button that opens its page on GitHub. */
function UpdateLink({ update }: { update: UpdateStatus }) {
  if (!update.available) return null
  return (
    <span className="update">
      <mark className="soho-hl">Version {update.available.version} is available.</mark>
      <button type="button" className="soho-btn" onClick={() => connected && MainWindow.openRelease()}>
        Download…
      </button>
    </span>
  )
}

/** When the app last looked for a release, in a few words. */
function lastChecked(update: UpdateStatus): string {
  if (update.checking) return 'Checking…'
  if (update.failure) return `${update.failure}.`
  if (update.lastChecked === undefined) return 'Not checked yet.'
  const when = new Date(update.lastChecked * 1000).toLocaleString(undefined, {
    dateStyle: 'medium',
    timeStyle: 'short',
  })
  return update.available ? `Last checked ${when}.` : `The driver is up to date. Last checked ${when}.`
}

/**
 * The app's own settings, which apply at once and stay on this Mac, apart from the printer's: whether it looks for new
 * driver releases on GitHub.
 */
function AppSettings({ update }: { update: UpdateStatus }) {
  return (
    <section>
      <h1 className="doc-heading">Settings</h1>
      <p className="lead">These are the app’s own settings, kept on this Mac. They apply at once.</p>
      <div className="checks">
        <label className="soho-check">
          <input
            type="checkbox"
            checked={update.enabled}
            onChange={(e) => connected && MainWindow.setUpdateChecks(e.target.checked)}
          />
          Check GitHub for new driver versions
        </label>
      </div>
      <p className="app-settings__note">At most once a day, when the app opens.</p>
      {update.enabled && (
        <div className="app-settings__status">
          <p className="airprint__status">{lastChecked(update)}</p>
          <UpdateLink update={update} />
          <button
            type="button"
            className="soho-btn"
            disabled={update.checking}
            onClick={() => connected && MainWindow.checkForUpdates()}
          >
            Check Now
          </button>
        </div>
      )}
    </section>
  )
}

/** A settings section when there are no settings to show. */
function Unavailable({ driver, busy }: { driver: DriverState; busy: boolean }) {
  return (
    <section>
      <h1 className="doc-heading">Settings</h1>
      <p className="lead">
        {busy ? 'Reading the settings from the driver…' : (advice(driver) ?? 'The driver gave no settings.')}
      </p>
    </section>
  )
}

/**
 * The dithering: the driver's styles, each shown as what it makes of the test target, drawn by the app with the
 * driver's own encoder. A style with a size setting, such as Halftone's cell, gets a ruler for it under the picture,
 * which redraws it live.
 */
function Style({ view, settings, change }: { view: MainWindowView; settings: PrinterSettings; change: Change }) {
  const options = (view.styles.length > 0 ? view.styles : [settings.style]).map((style) =>
    describe(view.dithering, style),
  )
  const chosen = options.find((option) => option.style === settings.style) ?? options[0]
  const size = chosen.size
  const key = (option: DitheringStyle) => `${option.style}@${sizeOf(option, settings)}`

  // Each style's sample at its size being edited: from the cache, or drawn by Swift and then cached. A result that
  // comes back after the size has moved on is kept in the cache but not shown.
  const [, redraw] = useState(0)
  const keys = options.map(key).join(' ')
  useEffect(() => {
    if (!connected) return
    let current = true
    for (const option of options) {
      const wanted = key(option)
      if (sampleCache.has(wanted)) continue
      MainWindow.sample(option.style, sizeOf(option, settings)).then((url) => {
        if (url) sampleCache.set(wanted, url)
        if (current) redraw((n) => n + 1)
      })
    }
    return () => {
      current = false
    }
    // The options and their sizes are all in `keys`.
  }, [keys])

  return (
    <section>
      <h1 className="doc-heading">Dithering</h1>
      <div className="style">
        <fieldset className="soho-choice">
          <legend className="soho-choice__legend">Algorithm</legend>
          {options.map((option) => (
            <label key={option.style} className="soho-choice__option">
              <input
                type="radio"
                className="soho-choice__input"
                name="style"
                checked={settings.style === option.style}
                onChange={() => change({ style: option.style })}
              />
              <span className="soho-choice__title">{titleOf(option)}</span>
            </label>
          ))}
        </fieldset>
        <div className="sample">
          <figure className="sample__figure">
            {/* 800 x 560 dots shown at 400 x 280: on a 2x screen, one screen pixel is one printed dot at 600 dpi.
                Every sample stays in the page, stacked, so changing style cross-fades between them. */}
            <div className="sample__prints">
              {options.map((option) => {
                const url = sampleCache.get(key(option))
                return url ? (
                  <img
                    key={option.style}
                    className={option === chosen ? 'is-shown' : undefined}
                    src={url}
                    width={400}
                    height={280}
                    alt={
                      option === chosen ? `The test target dithered with ${option.title}, dot for dot at 600 dpi.` : ''
                    }
                    aria-hidden={option === chosen ? undefined : true}
                  />
                ) : null
              })}
            </div>
            <figcaption>Simulated at 600 dpi, one screen pixel per dot: 1.33 × 0.93 inches.</figcaption>
          </figure>
          {size && (
            <Ruler
              label={size.title}
              values={size.values}
              recommended={size.recommended}
              value={sizeOf(chosen, settings)}
              format={(value) => describeSize(size, value)}
              onChange={(value) => change({ sizes: { ...settings.sizes, [size.attribute]: value } })}
            />
          )}
        </div>
      </div>
    </section>
  )
}

/** The printer's own toner saving, per quality mode. */
function Toner({ settings, change }: { settings: PrinterSettings; change: Change }) {
  return (
    <section>
      <h1 className="doc-heading">Toner Save</h1>
      <p className="lead">Apply toner save mode in these modes:</p>
      <div className="checks">
        <label className="soho-check">
          <input
            type="checkbox"
            checked={settings.tonerSaveDraft}
            onChange={(e) => change({ tonerSaveDraft: e.target.checked })}
          />
          Draft
        </label>
        <label className="soho-check">
          <input
            type="checkbox"
            checked={settings.tonerSaveNormal}
            onChange={(e) => change({ tonerSaveNormal: e.target.checked })}
          />
          Normal
        </label>
        <label className="soho-check">
          <input
            type="checkbox"
            checked={settings.tonerSaveFine}
            onChange={(e) => change({ tonerSaveFine: e.target.checked })}
          />
          Fine
        </label>
      </div>
    </section>
  )
}

/** The longest AirPrint name, in bytes of UTF-8: Bonjour takes one DNS label. */
const airPrintNameLimit = 63

/** Whether Bonjour won't take a name, counted as the driver gets it: without the spaces around it. */
const airPrintNameTooLong = (name: string) => new TextEncoder().encode(name.trim()).length > airPrintNameLimit

/** What the app found looking for the printer on the network, in a few words. */
function visibility(status: AirPrintStatus): string {
  switch (status.visibility) {
    case 'unknown':
      return 'Checking…'
    case 'off':
      return 'AirPrint is off.'
    case 'looking':
      return `Looking for “${status.name}”…`
    case 'visible':
      return `Ready. Nearby devices can see “${status.name}”.`
    case 'missing':
      return `Nearby devices can't see “${status.name}” right now.`
    case 'notAllowed':
      return 'Can’t check without permission. Allow Sister HL2030 in System Settings › Privacy & Security › Local Network.'
  }
}

/**
 * AirPrint: whether the driver announces the printer on the network, which is how iPhones, iPads and other Macs find
 * it, and the name they show; and whether the app, looking as they do, finds it there. Printing from this Mac goes
 * straight to the driver and needs none of it.
 */
function AirPrint({
  status,
  settings,
  change,
}: {
  status: AirPrintStatus
  settings: PrinterSettings
  change: Change
}) {
  // macOS asks the user, the first time, whether the app may look on the local network: only once this is shown.
  useEffect(() => {
    if (connected) MainWindow.lookForAirPrint()
  }, [])
  const tooLong = settings.airPrint && airPrintNameTooLong(settings.airPrintName)

  return (
    <section>
      <h1 className="doc-heading">AirPrint</h1>
      <p className="lead">Let iPhones, iPads and other Macs print to your HL-2030 over Wi‑Fi.</p>
      {/* What the printer is doing now, as saved, apart from the settings being edited below it. */}
      <div className="airprint__part">
        <h2 className="airprint__heading">Right Now</h2>
        <p className="airprint__status">{visibility(status)}</p>
        {status.visibility !== 'off' && (
          <p className="airprint__note">This Mac needs to stay on and awake for others to print.</p>
        )}
      </div>
      <div className="airprint__part airprint__part--settings">
        <h2 className="airprint__heading">Settings</h2>
        <div className="checks">
          <label className="soho-check">
            <input
              type="checkbox"
              checked={settings.airPrint}
              onChange={(e) => change({ airPrint: e.target.checked })}
            />
            Share this printer
          </label>
        </div>
        <label className={`soho-field airprint__name${tooLong ? ' soho-field--error' : ''}`}>
          <span className="soho-field__label">Printer Name</span>
          <input
            className="soho-field__input"
            type="text"
            value={settings.airPrintName}
            disabled={!settings.airPrint}
            spellCheck={false}
            onChange={(e) => change({ airPrintName: e.target.value })}
          />
          <span className="soho-field__hint">
            {tooLong ? 'That name is too long. Try something shorter.' : 'The name people see when they choose a printer.'}
          </span>
        </label>
      </div>
    </section>
  )
}

/** The ink levels: no darkness gets no ink, and the user chooses the mid point and the saturation point. */
function Ink({
  settings,
  change,
  canPrint,
  onPrint,
}: {
  settings: PrinterSettings
  change: Change
  canPrint: boolean
  onPrint: () => void
}) {
  const mid = settings.inkMidPoint
  const saturation = settings.inkSaturationPoint
  // The mid point as a share of the saturation point, which moving the saturation point keeps: 50 % of 100 % is 40 %
  // of 80 %. Held apart from the values, which are rounded to the step, so that dragging the saturation point back and
  // forth doesn't wear it away.
  const share = useRef(mid / saturation)
  const lastSet = useRef<{ mid: number; saturation: number } | undefined>(undefined)
  useEffect(() => {
    // A pair from elsewhere, such as Revert, Reset or the printer: start again from it.
    if (lastSet.current?.mid !== mid || lastSet.current?.saturation !== saturation) share.current = mid / saturation
  }, [mid, saturation])
  const set = (inkMidPoint: number, inkSaturationPoint: number) => {
    lastSet.current = { mid: inkMidPoint, saturation: inkSaturationPoint }
    change({ inkMidPoint, inkSaturationPoint })
  }
  const setMidPoint = (value: number) => {
    share.current = value / saturation
    set(value, saturation)
  }
  // The mid point follows in proportion, and stays a step above 0 and a step below the saturation point.
  const setSaturationPoint = (value: number) =>
    set(Math.min(Math.max(toInkStep(share.current * value), inkStep), value - inkStep), value)
  const isDefault = mid === inkDefaults.inkMidPoint && saturation === inkDefaults.inkSaturationPoint

  return (
    <section>
      <h1 className="doc-heading">Ink Levels</h1>
      <p className="lead">Enter the ink level used to represent a desired level of darkness.</p>
      <div className="ink">
        <div className="sliders">
          <Slider
            label="Mid Point"
            min={inkStep}
            max={Math.max(inkStep, saturation - inkStep)}
            value={mid}
            onChange={setMidPoint}
          />
          <Slider
            label="Saturation Point"
            min={2 * inkStep}
            max={100}
            value={saturation}
            onChange={setSaturationPoint}
          />
        </div>
        <Curve midpoint={mid} maximum={saturation} />
      </div>
      <div className="ink-actions">
        <button type="button" className="soho-btn" disabled={isDefault} onClick={() => change(inkDefaults)}>
          Reset
        </button>
        <button type="button" className="soho-btn" disabled={!canPrint} onClick={onPrint}>
          Print Calibration Page
        </button>
        <p className="ink-actions__note">Squares from 0 % to 100 % ink, printed without the ink levels above.</p>
      </div>
    </section>
  )
}

/** A continuous slider, as the design system draws it, that lands on its steps. */
function Slider({
  label,
  min,
  max,
  value,
  onChange,
  step = inkStep,
  format = inkLabel,
}: {
  label: string
  min: number
  max: number
  value: number
  onChange: (value: number) => void
  /** What it moves in; the ink step by default. */
  step?: number
  /** How it shows its value; as an ink level by default. */
  format?: (value: number) => string
}) {
  const fill = max > min ? ((value - min) / (max - min)) * 100 : 100
  return (
    <label className="soho-slider">
      <span className="soho-slider__head">
        <span className="soho-slider__label">{label}</span>
        <output className="soho-slider__value">{format(value)}</output>
      </span>
      <input
        className="soho-slider__input"
        type="range"
        min={min}
        max={max}
        step="any"
        value={value}
        style={{ '--fill': `${fill}%` } as CSSProperties}
        onChange={(e) => onChange(Math.round(Number(e.target.value) / step) * step)}
      />
    </label>
  )
}

/** How a ruler divides each of its steps: a mark every tenth, a longer one at the half. */
const rulerDivisions = 10

/**
 * A slider over a list of sizes drawn as a ruler: a double-headed arrow with the sizes evenly along it, whatever
 * their numbers, graduated in tenths of a step, each numbered under its mark, and the design system's paper tab as
 * the cursor. It has no highlighter fill, since a size is not an amount.
 */
function Ruler({
  label,
  values,
  recommended,
  value,
  onChange,
  format,
}: {
  label: string
  /** The sizes, ascending. */
  values: readonly number[]
  /** The size the driver recommends, starred under its mark, if there is one. */
  recommended?: number
  value: number
  onChange: (value: number) => void
  format: (value: number) => string
}) {
  const span = values.length - 1
  /** The step `value` is on: its own, or the nearest for a size the list lacks. */
  const index = values.reduce(
    (best, v, i) => (Math.abs(v - value) < Math.abs(values[best] - value) ? i : best),
    0,
  )
  /** Where a step sits along the cursor's travel, from 0 to 1. */
  const at = (step: number) => ({ '--at': span > 0 ? step / span : 0 }) as CSSProperties
  const marks = Array.from({ length: span * rulerDivisions + 1 }, (_, i) => i)
  return (
    <label className="soho-slider ruler">
      <span className="soho-slider__head">
        <span className="soho-slider__label">{label}</span>
        <output className="soho-slider__value">{format(value)}</output>
      </span>
      <span
        className={`ruler__body${recommended !== undefined && values.includes(recommended) ? ' ruler__body--starred' : ''}`}
      >
        <span className="ruler__scale" aria-hidden="true">
          <span className="ruler__shaft" />
          <svg className="ruler__wedge ruler__wedge--start" viewBox="0 0 12 9">
            <path d="M0 4.5 L12 0 V9 Z" />
          </svg>
          <svg className="ruler__wedge ruler__wedge--end" viewBox="0 0 12 9">
            <path d="M12 4.5 L0 0 V9 Z" />
          </svg>
          {marks.map((i) => (
            <span
              key={i}
              className={`ruler__mark${
                i % rulerDivisions === 0 ? ' ruler__mark--whole' : i % (rulerDivisions / 2) === 0 ? ' ruler__mark--half' : ''
              }`}
              style={at(i / rulerDivisions)}
            />
          ))}
          {values.map((n, i) => (
            <span key={n} className={`ruler__number${i === index ? ' is-current' : ''}`} style={at(i)}>
              {n}
              {n === recommended && <span className="ruler__star">{recommendedMark}</span>}
            </span>
          ))}
        </span>
        {/* It moves through the steps; what it stands for is the size on each. */}
        <input
          className="soho-slider__input"
          type="range"
          min={0}
          max={span}
          step={1}
          value={index}
          aria-valuetext={format(values[index])}
          onChange={(e) => onChange(values[Number(e.target.value)])}
        />
      </span>
    </label>
  )
}

/** The curve's plot, in pixels: its side, and the room around it for the scales, the titles and the arrows. */
const plot = { side: 140, left: 52, top: 20, right: 18, bottom: 44 }
/** A percentage on the curve's axes, as a pixel position. */
const plotX = (percent: number) => plot.left + (percent / 100) * plot.side
const plotY = (percent: number) => plot.top + plot.side - (percent / 100) * plot.side

/**
 * The ink curve as a graph: the darkness a page asks for across, the ink level it gets up, both from 0 % to 100 %.
 * A dotted grid every 10 %, the scale every 20 %, the driver's own straight line dashed, and the user's curve through
 * its two points, the mid point and the saturation point, which the sliders move.
 */
function Curve({ midpoint, maximum }: { midpoint: number; maximum: number }) {
  const gamma = Math.log2(maximum / Math.max(inkStep, Math.min(midpoint, maximum - inkStep)))
  const points = Array.from({ length: 41 }, (_, i) => {
    const x = (i / 40) * 100
    const y = maximum * Math.pow(x / 100, gamma)
    return `${plotX(x).toFixed(2)},${plotY(y).toFixed(2)}`
  })
  const tenths = Array.from({ length: 11 }, (_, i) => i * 10)
  const width = plot.left + plot.side + plot.right
  const height = plot.top + plot.side + plot.bottom
  const origin = { x: plotX(0), y: plotY(0) }
  return (
    <figure className="curve">
      <svg
        width={width}
        height={height}
        viewBox={`0 0 ${width} ${height}`}
        role="img"
        aria-label={`Mid point ${inkLabel(midpoint)} ink, saturation point ${inkLabel(maximum)} ink`}
      >
        <defs>
          <marker
            id="curve-arrow"
            viewBox="0 0 8 8"
            refX="7"
            refY="4"
            markerWidth="8"
            markerHeight="8"
            markerUnits="userSpaceOnUse"
            orient="auto"
          >
            <path className="curve__arrowhead" d="M1 1 L7 4 L1 7" />
          </marker>
        </defs>

        {tenths.slice(1).map((v) => (
          <g key={v} className="curve__grid">
            <line x1={plotX(v)} y1={plotY(0)} x2={plotX(v)} y2={plotY(100)} />
            <line x1={plotX(0)} y1={plotY(v)} x2={plotX(100)} y2={plotY(v)} />
          </g>
        ))}

        {tenths.map((v) => (
          <g key={v} className="curve__ticks">
            <line x1={plotX(v)} y1={origin.y} x2={plotX(v)} y2={origin.y + 4} />
            <line x1={origin.x - 4} y1={plotY(v)} x2={origin.x} y2={plotY(v)} />
          </g>
        ))}
        {tenths
          .filter((v) => v % 20 === 0)
          .map((v) => (
            <g key={v} className="curve__scale">
              <text x={plotX(v)} y={origin.y + 16} textAnchor="middle">
                {v}
              </text>
              <text x={origin.x - 7} y={plotY(v) + 4} textAnchor="end">
                {v}
              </text>
            </g>
          ))}

        {/* One path per axis: a marker goes on a path's last point only, and each needs its arrow. */}
        <path className="curve__axes" d={`M${origin.x} ${origin.y} H${plotX(100) + 12}`} markerEnd="url(#curve-arrow)" />
        <path className="curve__axes" d={`M${origin.x} ${origin.y} V${plotY(100) - 12}`} markerEnd="url(#curve-arrow)" />
        <text className="curve__title" x={plotX(50)} y={origin.y + 36} textAnchor="middle">
          Darkness (%)
        </text>
        <text
          className="curve__title"
          x={0}
          y={0}
          textAnchor="middle"
          transform={`translate(12 ${plotY(50)}) rotate(-90)`}
        >
          Ink level (%)
        </text>

        <path className="curve__calibrated" d={`M${origin.x} ${origin.y} L${plotX(100)} ${plotY(100)}`} />
        <polyline className="curve__ink" points={points.join(' ')} />
        <circle className="curve__point" cx={plotX(50)} cy={plotY(midpoint)} r={3.5} />
        <circle className="curve__point" cx={plotX(100)} cy={plotY(maximum)} r={3.5} />
      </svg>
    </figure>
  )
}
