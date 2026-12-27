import { defineConfig } from 'vite'
import react from '@vitejs/plugin-react'

export default defineConfig({
  plugins: [react()],
  server: {
    port: 5173,
    proxy: {
      '/api': 'http://127.0.0.1:5080',
      '/console': 'http://127.0.0.1:5080'
    }
  },
  // The shop UI is the Flutter app (served at /). This React build is only the system-owner console.
  base: '/platform/',
  build: {
    outDir: '../server-source/wwwroot/platform',
    emptyOutDir: true
  }
})
