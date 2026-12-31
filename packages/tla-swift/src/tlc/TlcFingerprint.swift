/// tla-ts src/tlc/fingerprint.ts, without its tables and caches for 32-bit numbers.
import Foundation

// TLC's FP64.Polys, the irreducible polynomials that -fp picks from.
private let polynomials: [UInt64] = [
  0x9114_98ae_0e66_bad6,
  0xda8a_0ba6_6dae_0181,
  0xc02f_176b_8f26_8d9f,
  0xd617_bb12_20fc_7812,
  0xc6fd_951a_d34f_9f74,
  0xdd18_97bd_9917_04d4,
  0xf539_4c54_1cbf_d343,
  0xb1dd_ed37_b5c7_b8f7,
  0xb713_ff61_039d_c632,
  0xdfb3_40cb_2fb0_3d43,
  0xbc3e_7e4c_5ecb_76a3,
  0xdbb4_b134_9cd7_058a,
  0xf53e_9dcb_9e91_5cdf,
  0xca5f_58e9_0dd0_1848,
  0x80e7_ff44_0689_1aa1,
  0xab54_1bf8_81fa_8571,
  0xbf27_4e07_ac54_99d5,
  0x939b_1ea9_3304_0a4e,
  0xb791_a595_448d_75b1,
  0x8bf8_8d6e_f855_63a2,
  0xecb3_3ec3_3951_3a53,
  0xfa2d_3e72_2db5_208a,
  0xb4e2_058a_ac47_9d24,
  0xafbd_6474_e721_3b82,
  0x98c1_694d_14ff_aeef,
  0xe188_fb5c_0a12_5e24,
  0xfa71_cc38_6548_7d80,
  0x8911_35f7_c1c9_4569,
  0xcf77_cdd1_6d22_e3e6,
  0xeb5e_3a1d_2e2b_b4b5,
  0x92f7_f5b6_9cd0_0c55,
  0xa9fb_be40_ca3b_9ae9,
  0x84a7_b33d_8529_5bde,
  0xebd4_680d_bb6f_dee2,
  0xa31f_c46a_0583_b4d0,
  0xa792_c94f_15de_3e49,
  0xd9d6_0a9f_eff4_521a,
  0x9227_ba31_dfdd_a04b,
  0xfb4c_89c6_07ce_162d,
  0xa89b_3b2e_0147_9cc0,
  0xb35a_0c2a_28b8_9f7d,
  0x91d0_b700_b99d_9ec2,
  0xf064_6bbd_a050_20b0,
  0xcb5d_5f63_ce04_3056,
  0xd276_b6a0_4f42_a1b8,
  0xbc1a_7a7d_bfeb_47a3,
  0xe138_acff_7a96_3036,
  0xed86_0223_c155_7ee7,
  0x9b24_91e9_8015_0ab6,
  0xe7e0_3dd8_a5b4_e59e,
  0xaaa3_f5ea_c516_783c,
  0xfe78_cc26_7a72_4180,
  0xc225_19a2_1edf_ac64,
  0xcdb2_9419_33fe_c60f,
  0xc5f4_8555_1ef3_8aa1,
  0xa192_93d2_50bd_3335,
  0xa4d4_c215_a50b_7afe,
  0xc115_5176_406a_5070,
  0xecad_aa82_00e1_23ec,
  0xbacf_e629_d58b_2f08,
  0xded9_9108_2148_cb42,
  0x9a0c_cbe5_deaa_88db,
  0x9a83_246f_3420_61bb,
  0xb714_8284_2297_ab05,
  0xf240_7eeb_9975_92bd,
  0xb7b4_3d4b_5c4c_4bcc,
  0xb339_a256_8221_ffe7,
  0xdb4b_6b37_9446_ef9e,
  0xe43c_205b_b5c0_b2b6,
  0xe8e1_d141_f19d_6db0,
  0xd19e_8710_a4ea_1c86,
  0x9704_cecf_a8d6_d07b,
  0xb0a3_5716_162c_3f26,
  0xa2a6_8c0c_f563_90ac,
  0xe4a7_4bc6_01c9_5b46,
  0xe668_fff6_7559_5e56,
  0xe0ea_77eb_e06f_abbb,
  0xa8bb_94f5_8527_9523,
  0xbeb6_67b4_2b68_4f21,
  0xd7b6_5410_189e_28af,
  0x8572_2037_beff_c5b9,
  0xe7e7_c5f7_7342_6204,
  0xa5fd_0cc8_e060_c6f4,
  0xb8f9_1ee9_065d_cf95,
  0xb404_7008_040f_8b50,
  0xecb9_ab62_91c8_cfcc,
  0xe08b_b9b7_0caa_d6df,
  0xd6e0_86a3_01d9_5d56,
  0xf6a8_08f5_f3fb_9da3,
  0xfa74_b8a8_ef86_fbc5,
  0xa0b6_b33b_a9e6_381c,
  0x8c78_7034_2787_3dbb,
  0xc551_6ea4_2301_1021,
  0xb075_cce8_528a_e7e2,
  0x92e4_a379_79e2_b13b,
  0xafc9_ab00_0ed8_1026,
  0xf187_3f2a_861a_518a,
  0xf885_d6b3_5770_192c,
  0xd2a8_2f27_f71f_5f7e,
  0xd5e7_a4dd_8beb_2d9f,
  0xbab9_e7e6_5dc2_3e0f,
  0xd5fc_877c_0bdf_5b85,
  0xab42_8169_b9f3_1c02,
  0xb7b1_351f_9266_d3ea,
  0xfad5_6491_4328_f635,
  0x9623_ecb1_000d_b9bd,
  0x88d3_71ec_6644_c892,
  0xd0a7_1270_573e_271c,
  0xbd20_0d76_3f9d_81b4,
  0x8484_fd96_374b_f2ea,
  0xe0d0_8107_4943_2294,
  0x8ebe_9dad_c886_58ba,
  0xf626_8c58_993a_e542,
  0xd6cc_88fe_d0d3_59c9,
  0xbcad_db8d_40a1_6690,
  0x9281_7c6d_b421_cbf6,
  0xac63_7211_20a3_71b5,
  0xd6cc_137f_dced_0820,
  0xf1c5_fbae_bb61_7bd7,
  0xac35_d78c_7652_37a5,
  0xbd0a_471f_a9a2_3116,
  0x943a_7031_b946_a5ae,
  0xe4e8_3520_cb1a_aebb,
  0xe92a_4b73_246d_d124,
  0xafc1_e070_787c_4c86,
  0xdfe8_4d42_cf06_286b,
  0x8b29_ec96_2e4b_964b,
  0x807e_b5de_812e_de0f,
  0xa3cd_7129_9c8b_3bfd,
  0x845b_8031_ef88_6f35,
  0x91f5_a5fa_9c55_15a5,
]

let fingerprintPolynomialCount = polynomials.count

func getFingerprintPolynomialValue(at index: Int) -> UInt64 {
  polynomials[index]
}

func getActiveFingerprintPolynomialIndex() -> Int {
  let shouldLock = isEngineMultiThreaded()
  if shouldLock { fingerprintLock.lock() }
  defer { if shouldLock { fingerprintLock.unlock() } }
  return activePolynomialIndex
}

private let polynomialByte = 0x80

// Leaf lock guarding slices and activePolynomialIndex when isEngineMultiThreaded() is true.
private let fingerprintLock = NSLock()
/// How each byte changes a fingerprint, for the byte itself and with one to three bytes after it.
nonisolated(unsafe) private var slices: [[UInt64]] = createSlices(0)
// fingerprintLock protects both the index and slices during worker searches.
nonisolated(unsafe) private var activePolynomialIndex = 0

private func currentFingerprintSlices() -> [[UInt64]] {
  let shouldLock = isEngineMultiThreaded()
  if shouldLock { fingerprintLock.lock() }
  defer { if shouldLock { fingerprintLock.unlock() } }
  return slices
}

private func createSlices(_ index: Int) -> [[UInt64]] {
  let polynomial = polynomials[index]
  var powers: [UInt64] = []
  var power: UInt64 = 1 << 63
  while powers.count < 72 {
    powers.append(power)
    power = (power >> 1) ^ (power & 1 == 0 ? 0 : polynomial)
  }
  let bytePowers = Array(powers[64..<72].reversed())
  var slices = [
    (0..<256).map { byte in
      bytePowers.enumerated().reduce(UInt64(0)) { value, item in
        (byte >> item.offset) & 1 == 1 ? value ^ item.element : value
      }
    }
  ]
  for zeros in 1..<4 {
    let first = slices[0]
    slices.append(slices[zeros - 1].map { ($0 >> 8) ^ first[Int($0 & 0xff)] })
  }
  return slices
}

func getFingerprintPolynomial() -> UInt64 {
  currentFingerprintSlices()[0][polynomialByte]
}

func setFingerprintPolynomial(_ index: Int) {
  let shouldLock = isEngineMultiThreaded()
  if shouldLock { fingerprintLock.lock() }
  defer { if shouldLock { fingerprintLock.unlock() } }
  if index == activePolynomialIndex { return }
  activePolynomialIndex = index
  slices = createSlices(index)
}

private let boolValue: UInt8 = 0
private let intValue: UInt8 = 1
private let stringValue: UInt8 = 3
private let setEnumValue: UInt8 = 5
private let fcnRcdValue: UInt8 = 9
private let modelValue: UInt8 = 21

private struct FingerprintExtension {
  var fingerprint: UInt64
  private let slices: [[UInt64]]

  fileprivate init(_ fingerprint: UInt64, _ slices: [[UInt64]]) {
    self.fingerprint = fingerprint
    self.slices = slices
  }

  private mutating func extendByte(_ byte: UInt8) {
    fingerprint = (fingerprint >> 8) ^ slices[0][Int(byte ^ UInt8(truncatingIfNeeded: fingerprint))]
  }

  private mutating func extendInt(_ word: Int) {
    let mixed = UInt32(truncatingIfNeeded: fingerprint) ^ UInt32(truncatingIfNeeded: word)
    fingerprint =
      (fingerprint >> 32) ^ slices[3][Int(mixed & 0xff)] ^ slices[2][Int(mixed >> 8 & 0xff)]
      ^ slices[1][Int(mixed >> 16 & 0xff)] ^ slices[0][Int(mixed >> 24)]
  }

  private mutating func extendStringScalar(_ value: TlaString) {
    extendByte(stringValue)
    extendInt(value.units.count)
    for unit in value.units { extendByte(UInt8(truncatingIfNeeded: unit)) }
  }

  private mutating func extendIntScalar(_ value: Int) {
    extendByte(intValue)
    extendInt(value)
  }

  private mutating func extendModelValue(_ value: ModelValue) {
    extendByte(modelValue)
    extendInt(getStringRank(value.name) + 1)
  }

  private mutating func extendSet(_ length: Int) {
    extendByte(setEnumValue)
    extendInt(length)
  }

  private mutating func extendFunction(_ length: Int) {
    extendByte(fcnRcdValue)
    extendInt(length)
  }

  fileprivate mutating func extendValue(_ value: Value) throws {
    let object: ObjectValue
    switch value {
    case .boolean(let value):
      extendByte(boolValue)
      return extendByte(value ? 116 : 102)
    case .number(let value): return extendIntScalar(value)
    case .string(let value): return extendStringScalar(value)
    case .object(let value): object = value
    }
    if object.kind == .modelValue { return extendModelValue(object.asModelValue) }
    if object.kind == .function || object.kind == .lazyFunction {
      let functionValue = object.kind == .function ? object.asFunction : try toFiniteFunction(value)
      if functionValue.writtenKeys != nil { functionValue.writtenKeys = nil }
      let domain = functionValue.domain
      let range = functionValue.range
      extendFunction(domain.length)
      for index in 0..<domain.length {
        try extendValue(domain[index])
        try extendValue(range[index])
      }
      return
    }
    if object.kind == .interval {
      let interval = object.asInterval
      let size = try getIntervalSize(interval.low, interval.high)
      extendSet(size)
      let end = interval.low + size
      var element = interval.low
      while element < end {
        extendIntScalar(element)
        element += 1
      }
      return
    }
    let set = object.kind == .set ? object.asSet : try toFingerprintedSet(object)
    if !isNormalizedSet(set) { setNormalized(set, true) }
    let elements = set.elements
    extendSet(elements.length)
    for element in elements { try extendValue(element) }
  }
}

private func toFingerprintedSet(_ value: ObjectValue) throws -> SetValue {
  if value.kind == .infiniteSet || value.kind == .sequenceSet {
    throw try createUnfingerprintableError(.object(value))
  }
  return try convertAndCacheSet(.object(value))
}

func getTlcFingerprint(_ state: ValueArray) throws -> UInt64 {
  let activeSlices = currentFingerprintSlices()
  var fingerprint = FingerprintExtension(activeSlices[0][polynomialByte], activeSlices)
  for value in state { try fingerprint.extendValue(value) }
  return fingerprint.fingerprint
}

func getTlcFingerprints(_ states: [ValueArray], _ order: [Int]) throws -> [UInt64] {
  let activeSlices = currentFingerprintSlices()
  let seed = activeSlices[0][polynomialByte]
  return try states.map { state in
    var fingerprint = FingerprintExtension(seed, activeSlices)
    for index in order { try fingerprint.extendValue(state[index]) }
    return fingerprint.fingerprint
  }
}
