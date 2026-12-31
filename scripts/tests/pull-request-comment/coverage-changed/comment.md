<!-- tla-swift -->

### tla-swift

Everything passes on this pull request's head. **It covers less than the base.**

#### Coverage that got worse

- No longer a rule: `isNotNegative`
- No longer called: `Cart.clear()`
- Not covered: `Cart.clear(at:) takes a any Decoder, and tla-swift doesn't know which values to try`
- Not covered: `code outside that sets items directly`
