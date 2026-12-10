// SPDX-License-Identifier: GPL-2.0-or-later
import { StrictMode } from 'react'
import { createRoot } from 'react-dom/client'
import { Page } from './page'
import './style.css'

createRoot(document.getElementById('app')!).render(
  <StrictMode>
    <Page />
  </StrictMode>,
)
