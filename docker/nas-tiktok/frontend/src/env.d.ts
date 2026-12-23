/// <reference types="vite/client" />

interface AndroidTVBridge {
  exitApp?: () => void
  showToast?: (msg: string) => void
}

interface AndroidMobileBridge {
  exitApp?: () => void
  showToast?: (msg: string) => void
}

interface Window {
  AndroidTV?: AndroidTVBridge
  AndroidMobile?: AndroidMobileBridge
  onTvKey?: (name: string) => void
}
