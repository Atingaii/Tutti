// Resolves the host's extensionless relative imports, such as './noise', to their .ts files.
export async function resolve(specifier, context, nextResolve) {
  try {
    return await nextResolve(specifier, context)
  } catch (error) {
    const relative = specifier.startsWith('./') || specifier.startsWith('../')
    if (!relative || /\.[cm]?[jt]s$/.test(specifier) || !context.parentURL?.endsWith('.ts')) {
      throw error
    }
    return nextResolve(`${specifier}.ts`, context)
  }
}
