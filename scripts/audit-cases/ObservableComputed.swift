import Observation
struct Field: Equatable { var text = ""; var isValid: Bool { !text.isEmpty } }
@Observable final class Form {
  var field = Field()
  private(set) var isSaved = false
  var name: String { get { field.text } set { field.text = newValue; isSaved = false } }
  func save() { isSaved = true }
}
/// @always
func ok(_ f: Form) -> Bool { !f.isSaved || f.field.isValid }
