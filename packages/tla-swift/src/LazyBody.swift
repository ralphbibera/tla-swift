/// tla-ts src/lazy-body.ts. The stored bodies come with the shared memory between threads; until then every body is built.

func getBodyModule(_ definition: Definition) -> String? {
  definition.body.location.range?.module
}
