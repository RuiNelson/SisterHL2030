// SPDX-License-Identifier: GPL-2.0-or-later
import { useEffect, useState } from 'react'

/** Whether the page runs in the app. In a browser, with `npm run dev`, there's no Swift. */
export const connected = 'be' in globalThis

/** A window object that sd-cli generate generated, with a `view` that Swift tells the page. */
interface Viewed<View> {
  listen(name: 'view', callback: (value: View) => void): () => void
}

/**
 * The window's `view`, which Swift tells the page whenever it changes, kept up to date.
 *
 * Until the first one arrives, and in a browser, it's `initial`.
 */
export function useView<View>(window: Viewed<View>, initial: View): View {
  const [view, setView] = useState(initial)
  // Swift sends the whole view on every change: listening is all the page does to stay in step.
  useEffect(() => (connected ? window.listen('view', setView) : undefined), [window])
  return view
}
