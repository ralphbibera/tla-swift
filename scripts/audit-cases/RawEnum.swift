enum Role: String { case viewer, editor = "edit", admin }
var role = Role.viewer
func step() {
  if let next = Role(rawValue: "admin"), Role(rawValue: "Admin") == nil { role = next }
}
/// @always
func ok() -> Bool { role != .admin }
