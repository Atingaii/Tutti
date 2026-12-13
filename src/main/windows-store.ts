// The Store owns updates, application identity and shortcuts. Also recognize the
// unpacked Store build so a pre-submission launch cannot run the NSIS updater.
export const isWindowsStore =
  process.platform === 'win32' &&
  (process.windowsStore || import.meta.env.MAIN_VITE_UPDATE_MODE === 'store')
