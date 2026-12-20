import { createContext, type ReactNode, type ComponentProps } from 'react'
import type { CatalogCard } from './catalog-card'
export type CardProps = Omit<ComponentProps<typeof CatalogCard>, 'verified'> & { verified: boolean }
export const Presentation = createContext<((props: CardProps) => ReactNode) | null>(null)
