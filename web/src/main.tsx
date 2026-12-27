import React from 'react'
import ReactDOM from 'react-dom/client'
import { BrowserRouter } from 'react-router-dom'
import App from './App'
// Self-hosted fonts: the shop often has no internet, and slow PCs should not wait on Google Fonts.
import '@fontsource/cairo/arabic-400.css'
import '@fontsource/cairo/arabic-600.css'
import '@fontsource/cairo/arabic-700.css'
import '@fontsource/cairo/arabic-800.css'
import '@fontsource/cairo/latin-400.css'
import '@fontsource/cairo/latin-700.css'
import '@fontsource/jetbrains-mono/latin-700.css'
import './styles.css'
import { applyTheme, getTheme } from './theme'

applyTheme(getTheme())



ReactDOM.createRoot(document.getElementById('root')!).render(
  <React.StrictMode>
    <BrowserRouter basename="/platform">
      <App />
    </BrowserRouter>
  </React.StrictMode>
)
