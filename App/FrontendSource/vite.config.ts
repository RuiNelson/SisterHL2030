// SPDX-License-Identifier: GPL-2.0-or-later
import react from '@vitejs/plugin-react'
import { fileURLToPath } from 'node:url'
import { defineConfig } from 'vite'

// The HTML file of the window's page, at the root of the frontend: a CassettePage serves the directory of its index
// file, with the assets folder that Vite writes beside it.
const page = (name: string) => fileURLToPath(new URL(`${name}.html`, import.meta.url))

export default defineConfig({
  // The page goes into ../Sources/Frontend, which Scripts/Run.py packs into the cassette. Vite doesn't empty that
  // directory, because that would remove its .gitignore: Scripts/BuildFrontend.py does, keeping the .gitignore.
  base: './',
  build: {
    outDir: '../Sources/Frontend',
    emptyOutDir: false,
    // The app runs from macOS 12.3, whose WebKit is Safari 15.4's: Vite's own default would leave in syntax and CSS
    // that it can't read.
    target: 'safari15.4',
    rollupOptions: {
      input: {
        main: page('main'),
      },
    },
    // The licences of the packages that the page bundles, which go with it.
    license: { fileName: 'Licenses.md' },
  },
  plugins: [react()],
})
