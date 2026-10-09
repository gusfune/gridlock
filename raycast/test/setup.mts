/** Resolves `@raycast/api` to a stub, so `mock.module` can replace it outside Raycast. */
import { registerHooks } from "node:module"

const stubUrl = new URL("./raycast-api-stub.mts", import.meta.url).href

registerHooks({
  resolve: (specifier, context, nextResolve) =>
    specifier === "@raycast/api" ? { url: stubUrl, shortCircuit: true } : nextResolve(specifier, context),
})
