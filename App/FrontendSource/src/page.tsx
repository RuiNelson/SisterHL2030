// SPDX-License-Identifier: GPL-2.0-or-later
import { useEffect, useState, type CSSProperties } from 'react'
import styleCatalogue from './assets/samples/styles.json'
import thumbDown from './assets/thumb-down.svg?raw'
import thumbUp from './assets/thumb-up.svg?raw'
import {
  MainWindow,
  type DriverState,
  type MainWindowView,
  type PrinterSettings,
  type Supply,
} from './bridge/MainWindow'
import { connected, useView } from './useView'

const initial: MainWindowView = {
  driver: { daemonRunning: false, printerRegistered: false, settingsSupported: false },
  styles: [],
  supplies: [],
  failed: false,
}

/** Every print style's sample, rendered from the encoder on each build, by keyword: `pencil` -> its PNG's URL. */
const samples: Record<string, string> = Object.fromEntries(
  Object.entries(
    import.meta.glob<string>('./assets/samples/*.png', { eager: true, query: '?url', import: 'default' }),
  ).map(([path, url]) => [path.replace(/^.*\/(.+)\.png$/, '$1'), url]),
)

/** Each style's title, from the encoder's list as the build found it: `pencil` -> `Atkinson`. */
const titles: Record<string, string> = Object.fromEntries(styleCatalogue.map((entry) => [entry.style, entry.title]))

/** The sections of the sidebar. */
type Section = 'status' | 'style' | 'toner' | 'ink'

/** Changes some of the settings being edited. */
type Change = (part: Partial<PrinterSettings>) => void

// The whole window, title bar included: it has no frame, so the page draws it. The toolbar and the sidebar are marked
// data-be-drag, which moves the window; their buttons keep their clicks.
export function Page() {
  const view = useView(MainWindow, initial)
  const [section, setSection] = useState<Section>('status')
  const [draft, setDraft] = useState<PrinterSettings | undefined>(view.settings)
  // Whenever Swift reads the settings again, edit from what the printer has.
  useEffect(() => setDraft(view.settings), [view.settings])

  const busy = view.activity !== undefined
  const changed = draft !== undefined && JSON.stringify(draft) !== JSON.stringify(view.settings)
  const change: Change = (part) => draft && setDraft({ ...draft, ...part })
  const save = () => draft && connected && MainWindow.apply(draft)

  return (
    <div className="app soho-window soho-ui">
      <header className="soho-toolbar" data-be-drag>
        <div className="lights" aria-label="Window">
          <button type="button" aria-label="Close" onClick={() => connected && MainWindow.closeWindow()} />
          {/* SwiftDuet will minimise a frameless window; until then this light does nothing. */}
          <button type="button" aria-label="Minimize" />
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
          onClick={() => setDraft(view.settings)}
        >
          Revert
        </button>
        <button type="button" className="soho-btn soho-btn--primary" disabled={busy || !changed} onClick={save}>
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
            Print style
          </Item>
          <Item section="toner" current={section} onSelect={setSection}>
            Toner save
          </Item>
          <Item section="ink" current={section} onSelect={setSection}>
            Ink
          </Item>
        </div>
      </nav>

      <main className="soho-content">
        {section === 'status' && <Status view={view} busy={busy} />}
        {section !== 'status' && !draft && <Unavailable driver={view.driver} busy={busy} />}
        {section === 'style' && draft && <Style styles={view.styles} settings={draft} change={change} />}
        {section === 'toner' && draft && <Toner settings={draft} change={change} />}
        {section === 'ink' && draft && <Ink settings={draft} change={change} />}

        {view.message && view.failed && <p className="failure soho-note">{view.message}</p>}
      </main>
    </div>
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
        <dd>{driver.installedVersion ?? 'Not installed'}</dd>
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
 * The toner as a thumb up or down. Its sensor only knows OK, low and empty, which the driver
 * reports as 100, 15 and 0, so a percentage would claim a precision it doesn't have.
 */
function TonerVerdict({ supply }: { supply: Supply }) {
  const ok = supply.level > 15
  const word = ok ? 'OK' : supply.level === 0 ? 'Empty' : 'Low'
  return (
    <div className={`verdict${ok ? '' : ' verdict--red'}`} role="img" aria-label={`${supply.name}: ${word}`}>
      <span className="verdict__hand" aria-hidden="true" dangerouslySetInnerHTML={{ __html: ok ? thumbUp : thumbDown }} />
      <span className="soho-percent__label">{supply.name}</span>
      <span className="soho-percent__value">{word}</span>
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
 * The halftone style: every style the driver offers, in its order, with what each makes of the test target.
 *
 * The list is the driver's, not the page's, so a new dithering algorithm shows up here as soon as the driver has it. A
 * style this build of the app has no sample for still appears, with its keyword as its name and an empty sheet.
 */
function Style({ styles, settings, change }: { styles: readonly string[]; settings: PrinterSettings; change: Change }) {
  const options = (styles.length > 0 ? styles : [settings.style]).map((style) => ({
    style,
    title: titles[style] ?? style.charAt(0).toUpperCase() + style.slice(1),
    sample: samples[style] as string | undefined,
  }))
  const chosen = options.find((option) => option.style === settings.style) ?? options[0]
  return (
    <section>
      <h1 className="doc-heading">Print style</h1>
      <div className="style">
        <fieldset className="soho-choice">
          <legend className="soho-choice__legend">Dithering</legend>
          {options.map((option) => (
            <label key={option.style} className="soho-choice__option">
              <input
                type="radio"
                className="soho-choice__input"
                name="style"
                checked={settings.style === option.style}
                onChange={() => change({ style: option.style })}
              />
              <span className="soho-choice__title">{option.title}</span>
            </label>
          ))}
        </fieldset>
        <figure className="sample">
          {/* 800 x 560 dots shown at 400 x 280: on a 2x screen, one screen pixel is one printed dot at 600 dpi. Every
              sample stays in the page, stacked, so changing style cross-fades between them. */}
          <div className="sample__prints">
            {options.map((option) =>
              option.sample ? (
                <img
                  key={option.style}
                  className={option === chosen ? 'is-shown' : undefined}
                  src={option.sample}
                  width={400}
                  height={280}
                  alt={option === chosen ? `The test target dithered with ${option.title}, dot for dot at 600 dpi.` : ''}
                  aria-hidden={option === chosen ? undefined : true}
                />
              ) : null,
            )}
          </div>
          <figcaption>Simulated at 600 dpi, one screen pixel per dot: 1.33 × 0.93 inches.</figcaption>
        </figure>
      </div>
    </section>
  )
}

/** The printer's own toner saving, per quality mode. */
function Toner({ settings, change }: { settings: PrinterSettings; change: Change }) {
  return (
    <section>
      <h1 className="doc-heading">Toner save</h1>
      <p className="lead">The printer lays down less toner in the modes you tick. Greys are dithered the same either way.</p>
      <div className="checks">
        <label className="soho-check">
          <input
            type="checkbox"
            checked={settings.tonerSaveDraft}
            onChange={(e) => change({ tonerSaveDraft: e.target.checked })}
          />
          Save toner in Draft
        </label>
        <label className="soho-check">
          <input
            type="checkbox"
            checked={settings.tonerSaveNormal}
            onChange={(e) => change({ tonerSaveNormal: e.target.checked })}
          />
          Save toner in Normal
        </label>
        <label className="soho-check">
          <input
            type="checkbox"
            checked={settings.tonerSaveFine}
            onChange={(e) => change({ tonerSaveFine: e.target.checked })}
          />
          Save toner in Fine
        </label>
      </div>
    </section>
  )
}

/** The ink curve: white always gets none, and the user chooses mid-grey and black. */
function Ink({ settings, change }: { settings: PrinterSettings; change: Change }) {
  // The midpoint has to stay below the maximum: moving the maximum under it carries it down.
  const setMaximum = (inkMaximum: number) =>
    change({ inkMaximum, inkMidpoint: Math.min(settings.inkMidpoint, Math.max(1, inkMaximum - 1)) })

  return (
    <section>
      <h1 className="doc-heading">Ink</h1>
      <p className="lead">White always gets no toner. Choose how much mid-grey and black ask for.</p>
      <div className="ink">
        <div className="sliders">
          <Slider
            label="Mid-grey"
            min={1}
            max={Math.max(1, settings.inkMaximum - 1)}
            value={settings.inkMidpoint}
            onChange={(inkMidpoint) => change({ inkMidpoint })}
          />
          <Slider label="Black" min={2} max={100} value={settings.inkMaximum} onChange={setMaximum} />
        </div>
        <Curve midpoint={settings.inkMidpoint} maximum={settings.inkMaximum} />
      </div>
    </section>
  )
}

/** A continuous slider, as the design system draws it, holding whole percentages. */
function Slider({
  label,
  min,
  max,
  value,
  onChange,
}: {
  label: string
  min: number
  max: number
  value: number
  onChange: (value: number) => void
}) {
  const fill = max > min ? ((value - min) / (max - min)) * 100 : 100
  return (
    <label className="soho-slider">
      <span className="soho-slider__head">
        <span className="soho-slider__label">{label}</span>
        <output className="soho-slider__value">{value} %</output>
      </span>
      <input
        className="soho-slider__input"
        type="range"
        min={min}
        max={max}
        step="any"
        value={value}
        style={{ '--fill': `${fill}%` } as CSSProperties}
        onChange={(e) => onChange(Math.round(Number(e.target.value)))}
      />
    </label>
  )
}

/** The curve the driver draws, x -> maximum · x^g through mid-grey, in pen over the calibrated straight line. */
function Curve({ midpoint, maximum }: { midpoint: number; maximum: number }) {
  const gamma = Math.log2(maximum / Math.max(1, Math.min(midpoint, maximum - 1)))
  const points = Array.from({ length: 33 }, (_, i) => {
    const x = i / 32
    const y = (maximum / 100) * Math.pow(x, gamma)
    return `${(x * 100).toFixed(2)},${(100 - y * 100).toFixed(2)}`
  })
  return (
    <figure className="curve">
      <svg viewBox="-4 -4 108 108" role="img" aria-label={`Mid-grey asks for ${midpoint} %, black for ${maximum} %`}>
        <path className="curve__axes" d="M0 0 V100 H100" />
        <path className="curve__calibrated" d="M0 100 L100 0" />
        <polyline className="curve__ink" points={points.join(' ')} />
        <circle className="curve__point" cx={50} cy={100 - midpoint} r={2.5} />
      </svg>
      <figcaption>From white to black</figcaption>
    </figure>
  )
}
