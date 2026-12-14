import type { FlatNamespace, ParseKeys } from 'i18next'
import { Trans as RichText, type TransProps } from 'react-i18next'
import type { ReactElement } from 'react'

// Infer only from ns. Inferring the catalog from every interpolation as well
// can exhaust TypeScript's recursion limit and fall back to the default ns.
type CatalogText<N extends FlatNamespace> = {
  ns: N
  i18nKey: ParseKeys<NoInfer<N>>
  components: TransProps<never>['components']
  count?: number
  values?: Readonly<Record<string, unknown>>
}

export const Trans = RichText as <const N extends FlatNamespace>(
  props: CatalogText<N>,
) => ReactElement
