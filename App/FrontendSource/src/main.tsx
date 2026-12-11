// SPDX-License-Identifier: GPL-2.0-or-later
import '@fontsource/permanent-marker/400.css'
import { StrictMode } from 'react'
import { createRoot } from 'react-dom/client'
import { Page } from './page'
import './soho/tokens.css'
import './soho/bundle.css'
import './app.css'

createRoot(document.getElementById('app')!).render(
  <StrictMode>
    <Page />
  </StrictMode>,
)
