import type { TuttiApi } from '@shared/ipc'

declare global {
  interface Window {
    tutti: TuttiApi
    kettu: TuttiApi
  }
}
