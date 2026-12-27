/// <reference types="vite/client" />

// Vite handles CSS and other asset imports at build time.
declare module '*.css' {
  const content: string
  export default content
}
