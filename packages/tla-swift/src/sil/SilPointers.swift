/// Memory that pointers reach. A pointer is `[o |-> object, i |-> position]`, where the object is a
/// sequence in the heap. Leaving an object stops the check.
let silPointerModule = #"""
  SilOutside == Assert(FALSE, "tla-swift found a pointer used outside its memory")
  SilGet(h, p, n) == IF n < 0 \/ p.i < 0 \/ p.i + n > Len(h[p.o]) THEN SilOutside ELSE SubSeq(h[p.o], p.i + 1, p.i + n)
  SilPut(h, p, s) ==
    IF p.i < 0 \/ p.i + Len(s) > Len(h[p.o]) THEN SilOutside
    ELSE [h EXCEPT ![p.o] = [silI \in 1..Len(h[p.o]) |-> IF silI > p.i /\ silI <= p.i + Len(s) THEN s[silI - p.i] ELSE h[p.o][silI]]]
  SilRepeat(x, n) == IF n < 0 THEN SilOutside ELSE [silI \in 1..n |-> x]
  SilMove(p, n) == [o |-> p.o, i |-> p.i + n]
  SilApart == Assert(FALSE, "tla-swift can't model how pointers to different memory compare, which changes in every run")
  SilBefore(a, b) == IF a.o = b.o THEN a.i < b.i ELSE SilApart
  SilDistance(a, b) == IF a.o = b.o THEN a.i - b.i ELSE SilApart
  SilFree(h, o) == IF Len(h) = o THEN SubSeq(h, 1, o - 1) ELSE h
  """#

/// Library functions that call a closure with pointers to something.
enum SilPointerCall {
  case array(isMutable: Bool)
  case value(isMutable: Bool)
  case buffer(header: Bool, elements: Bool)
  /// Makes a buffer whose header the closure returns.
  case makeBuffer
}

func silPointerCall(_ symbol: String) -> SilPointerCall? {
  if symbol.hasPrefix("@$sSa30withUnsafeMutableBufferPointer") { return .array(isMutable: true) }
  if symbol.hasPrefix("@$sSa23withUnsafeBufferPointer") { return .array(isMutable: false) }
  for buffer in ["@$ss22_ContiguousArrayBufferV", "@$ss12_ArrayBufferV"]
  where symbol.hasPrefix(buffer) {
    let name = symbol.dropFirst(buffer.count)
    if name.hasPrefix("30withUnsafeMutableBufferPointer") { return .array(isMutable: true) }
    if name.hasPrefix("23withUnsafeBufferPointer") { return .array(isMutable: false) }
  }
  if symbol.hasPrefix("@$ss24withUnsafeMutablePointer2to") { return .value(isMutable: true) }
  if symbol.hasPrefix("@$ss17withUnsafePointer2to") { return .value(isMutable: false) }
  if symbol.hasPrefix("@$ss20ManagedBufferPointerV") {
    // The mangled names shorten the words that the type's name has too.
    if symbol.contains("11bufferClass15minimumCapacity16makingHeaderWith") { return .makeBuffer }
    if symbol.contains("017withUnsafeMutableC8ToHeader") {
      return .buffer(header: true, elements: false)
    }
    if symbol.contains("017withUnsafeMutableC10ToElements") {
      return .buffer(header: false, elements: true)
    }
    if symbol.contains("25withUnsafeMutablePointers") {
      return .buffer(header: true, elements: true)
    }
    return nil
  }
  guard symbol.hasPrefix("@$ss13ManagedBufferC") else { return nil }
  if symbol.contains("6create15minimumCapacity16makingHeaderWith") { return .makeBuffer }
  if symbol.contains("32withUnsafeMutablePointerToHeader") {
    return .buffer(header: true, elements: false)
  }
  if symbol.contains("34withUnsafeMutablePointerToElements") {
    return .buffer(header: false, elements: true)
  }
  if symbol.contains("25withUnsafeMutablePointers") { return .buffer(header: true, elements: true) }
  return nil
}

/// Whether a library function reads or changes memory through a pointer.
func silUsesPointers(_ symbol: String) -> Bool {
  silPointerCall(symbol) != nil || silPointerEffect(symbol) != nil
}

func isSilPointerType(_ type: String) -> Bool {
  ["UnsafeMutablePointer<", "UnsafePointer<", "UnsafeMutableRawPointer", "UnsafeRawPointer"]
    .contains(where: type.hasPrefix)
}

/// `$h` is the heap before the call.
func silPointerEffect(_ symbol: String) -> SilEffect? {
  switch symbol {
  case "@$sSpsRi_zrlE10initialize2toyxn_tF", "@$sSp10initialize2toyx_tF":
    return SilEffect(heap: "SilPut($h, $1, <<$0>>)")
  case "@$sSp10initialize9repeating5countyx_SitF", "@$sSp6update9repeating5countyx_SitF",
    "@$sSp6assign9repeating5countyx_SitF":
    return SilEffect(heap: "SilPut($h, $2, SilRepeat($0, $1))")
  case "@$sSp10initialize4from5countySPyxG_SitF", "@$sSp6assign4from5countySPyxG_SitF",
    "@$sSp6update4from5countySPyxG_SitF", "@$sSp10moveAssign4from5countySpyxG_SitF",
    "@$sSp10moveUpdate4from5countySpyxG_SitF", "@$sSp14moveInitialize4from5countySpyxG_SitF",
    "@$sSpsRi_zrlE14moveInitialize4from5countySpyxG_SitF",
    "@$sSpsRi_zrlE10moveUpdate4from5countySpyxG_SitF":
    return SilEffect(heap: "SilPut($h, $2, SilGet($h, $0, $1))")
  case "@$sSp12deinitialize5countSvSi_tF", "@$sSpsRi_zrlE12deinitialize5countSvSi_tF":
    return SilEffect(result: "$1", heap: "$h")
  // The end is left out, because it is counted in bytes.
  case "@$sSr12deinitializeSwyF", "@$sSrsRi_zrlE12deinitializeSwyF":
    return SilEffect(result: "[_position |-> $0._position, _end |-> 0]", heap: "$h")
  case "@$sSp10deallocateyyF", "@$sSpsRi_zrlE10deallocateyyF": return SilEffect(heap: "$h")
  case "@$sSp8allocate8capacitySpyxGSi_tFZ", "@$sSpsRi_zrlE8allocate8capacitySpyxGSi_tFZ":
    return SilEffect(
      result: "[o |-> Len($h) + 1, i |-> 0]", heap: "Append($h, SilRepeat(0, $0))")
  case "@$ss20ManagedBufferPointerV06unsafeB6ObjectAByxq_GyXl_tcfC",
    "@$ss20ManagedBufferPointerV6bufferyXlvg",
    "@$ss20ManagedBufferPointerV25_uncheckedUnsafeBufferObjectAByxq_GyXl_tcfC":
    return SilEffect(result: "$0")
  case "@$ss20ManagedBufferPointerV17isUniqueReferenceSbyF": return SilEffect(result: "FALSE")
  case "@$ss20ManagedBufferPointerV6headerxvg":
    return SilEffect(result: "$h[$h[$0].header][1]", heap: "$h")
  case "@$ss20ManagedBufferPointerV8capacitySivg", "@$ss13ManagedBufferC8capacitySivg",
    "@$ss13ManagedBufferCsRi__rlE8capacitySivg":
    return SilEffect(result: "Len($h[$h[$0].tail])", heap: "$h")
  default: return nil
  }
}
