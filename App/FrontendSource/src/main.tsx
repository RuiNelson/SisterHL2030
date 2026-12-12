// SPDX-License-Identifier: GPL-2.0-or-later
import '@fontsource/permanent-marker/400.css'
import { StrictMode } from 'react'
import { createRoot } from 'react-dom/client'
import { Page } from './page'
import './soho/tokens.css'
import './soho/bundle.css'
import './app.css'

// The webview's own menu offers Reload, which only resets the page; a native app has no menu there. A text field keeps
// its menu, for Cut, Copy, Paste and spelling.
document.addEventListener('contextmenu', (event) => {
  const target = event.target
  const editable =
    target instanceof HTMLTextAreaElement ||
    (target instanceof HTMLInputElement && ['text', 'search', 'email', 'url'].includes(target.type)) ||
    (target instanceof HTMLElement && target.isContentEditable)
  if (!editable) event.preventDefault()
})

createRoot(document.getElementById('app')!).render(
  <StrictMode>
    <Page />
  </StrictMode>,
)
