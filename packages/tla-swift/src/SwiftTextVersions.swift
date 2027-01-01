/// Where Swift 6.0 with Unicode 15.0 and Swift 6.4 with Unicode 17.0 divide text into other Characters.
/// Found by comparing both for every scalar of Unicode 15.0 next to scalars of each kind.

/// Scalars that matter next to a zero width joiner, or to one of `swiftTextViramas`.
let swiftTextJoinedScalars = parseScalarRanges(
  """
  cc0 cc7-cc8 cca-ccb 1715 1734 1b3b 1b3d 1b43-1b44 1baa 1bf2-1bf3 2388 2605 2607-260d 260f-2610
  2612 2616-2617 2619-261c 261e-261f 2621 2624-2625 2627-2629 262b-262d 2630-2637 263b-263f 2641
  2643-2647 2654-265e 2661-2662 2664 2667 2669-267a 267c-267d 2680-2685 2690-2691 2698 269a
  269d-269f 26a2-26a6 26a8-26a9 26ac-26af 26b2-26bc 26bf-26c3 26c6-26c7 26c9-26cd 26d0 26d2
  26d5-26e8 26eb-26ef 26f6 26fb-26fc 26fe-2701 2703-2704 270e 2710-2711 2765-2767 a953 a9c0 111c0
  11235 1134d 116b6 1171e 1193d 11f41 16ff0-16ff1 1d166 1d16d 1f000-1f003 1f005-1f02b 1f030-1f093
  1f0a0-1f0ae 1f0b1-1f0bf 1f0c1-1f0ce 1f0d1-1f0f5 1f10d-1f10f 1f12f 1f16c-1f16f 1f1ad 1f260-1f265
  1f322-1f323 1f394-1f395 1f398 1f39c-1f39d 1f3f1-1f3f2 1f3f6 1f4fe 1f546-1f548 1f54f 1f568-1f56e
  1f571-1f572 1f57b-1f586 1f588-1f589 1f58e-1f58f 1f591-1f594 1f597-1f5a3 1f5a6-1f5a7 1f5a9-1f5b0
  1f5b3-1f5bb 1f5bd-1f5c1 1f5c5-1f5d0 1f5d4-1f5db 1f5df-1f5e0 1f5e2 1f5e4-1f5e7 1f5e9-1f5ee
  1f5f0-1f5f2 1f5f4-1f5f9 1f6c6-1f6ca 1f6d3-1f6d4 1f6e6-1f6e8 1f6ea 1f6f1-1f6f2 1f774-1f776
  1f77b-1f77f 1f7d5-1f7d9 1f8b0-1f8b1 1fa00-1fa53 1fa60-1fa6d
  """)

/// The viramas that join consonants into one Character since Unicode 15.1.
let swiftTextViramas: Set<UInt32> = [0x94D, 0x9CD, 0xACD, 0xB4D, 0xC4D, 0xD4D]

/// Scalars that matter next to one of `swiftTextViramas`, with only marks in between.
let swiftTextConjunctScalars = parseScalarRanges(
  """
  34f 488-489 7a6-7b0 900-902 93a 941-948 955-957 962-963 981 9be 9c1-9c4 9d7 9e2-9e3 a01-a02
  a15-a28 a2a-a30 a32-a33 a35-a36 a38-a39 a41-a42 a47-a48 a4b-a4c a51 a59-a5c a5e a70-a71 a75
  a81-a82 ac1-ac5 ac7-ac8 ae2-ae3 afa-aff b01 b3e-b3f b41-b44 b55-b57 b62-b63 b82 b95 b99-b9a b9c
  b9e-b9f ba3-ba4 ba8-baa bae-bb9 bbe bc0 bd7 c00 c04 c3e-c40 c46-c48 c4a-c4c c62-c63 c81 c95-ca8
  caa-cb3 cb5-cb9 cbf-cc0 cc2 cc6-cc8 cca-ccc cd5-cd6 cde ce2-ce3 d00-d01 d3e d41-d44 d57 d62-d63
  d81 d9a-db1 db3-dbb dbd dc0-dc6 dcf dd2-dd4 dd6 ddf e01-e2e e31 e34-e37 e47 e4c-e4e e81-e82 e84
  e86-e8a e8c-ea3 ea5 ea7-eae eb1 eb4-eb7 ebb-ebc ecc-ece edc-edf f40-f47 f49-f6c f73 f75-f79 f7e
  f81 f8d-f97 f99-fbc 1021-102a 102d-1030 1032-1036 103d-103e 1052-1055 1058-1059 105e-1060
  1071-1074 1082 1085-1086 109d 1703-1713 1715 171f 1723-1734 1743-1753 1763-176c 176e-1770
  1772-1773 17a3-17b5 17b7-17bd 17c6 17c9-17d1 17d3 180b-180d 180f 1885-1886 1901-191e 1920-1922
  1927-1928 1932 1950-1962 1980-19ab 1a00-1a16 1a1b 1a4d-1a52 1a56 1a58-1a5e 1a62 1a65-1a6c
  1a73-1a74 1abe 1b00-1b03 1b0b-1b0c 1b35-1b3d 1b42-1b44 1b80-1b81 1b83-1b89 1ba2-1ba5 1ba8-1baa
  1bac-1bad 1bc0-1be3 1be8-1be9 1bed 1bef-1bf3 1c00-1c23 1c2c-1c33 1c36 1c4d-1c4f 20dd-20e0
  20e2-20e4 a670-a672 a802 a807-a822 a825-a826 a840-a85d a862-a865 a869-a870 a872 a892-a8b3 a8c5
  a8ff a90a-a921 a926-a92a a930-a951 a953 a980-a982 a9b6-a9b9 a9bc-a9bd a9c0 a9e5 aa06-aa2e
  aa31-aa32 aa35-aa36 aa43 aa4c aa7c aa80-aaaf aae0-aae1 aaec-aaed abce-abcf abd1 abe5 abe8
  fe00-fe0f ff9e-ff9f 10a01-10a03 10a05-10a06 10a0c 10a0e 11001 11013-11045 11073-11075
  11080-11081 1108d-110af 110b3-110b6 110c2 11103-11106 11127-1112b 1112d-11132 11155-11172
  11180-11181 11191-111b2 111b6-111be 111c0 111c9 111cb-111cc 111cf 11208-11211 11213-1122b
  1122f-11231 11234-11235 11237 1123e-1123f 11241 11284-11286 11288 1128a-1128d 1128f-1129d
  1129f-112a8 112ba-112df 112e3-112e8 11300-11301 11315-11328 1132a-11330 11332-11333 11335-11339
  1133e 11340 1134d 11357 1140e-11434 11438-1143f 11443-11444 1148f-114b0 114b3-114b8 114ba 114bd
  114bf-114c0 1158e-115af 115b2-115b5 115bc-115bd 115dc-115dd 1160e-1162f 11633-1163a 1163d 11640
  1168a-116ab 116ad 116b0-116b6 116b8 11700-1171a 1171d 1171f 11722-11725 11727-1172a 11740-11746
  1180a-1182b 1182f-11837 11900-11906 11909 11930 1193b-1193d 119ae-119d0 119d4-119d7 119da-119db
  11a00-11a0a 11a33 11a35-11a38 11a3b-11a3e 11a50-11a56 11a59-11a5b 11a8a-11a96 11a98 11c0e-11c2e
  11c30-11c36 11c38-11c3d 11c72-11c8f 11c92-11ca7 11caa-11cb0 11cb2-11cb3 11cb5-11cb6 11d0c-11d36
  11d3a 11d3c-11d3d 11d3f-11d41 11d43 11d47 11d6c-11d89 11d90-11d91 11d95 11ee0-11ef1 11ef3-11ef4
  11f00-11f01 11f04-11f10 11f36-11f3a 11f40-11f41 13440 13447-13455 16f4f 16f8f-16f92 16fe4
  16ff0-16ff1 1bc9d 1cf00-1cf2d 1cf30-1cf46 1d166 1d16d 1da00-1da36 1da3b-1da6c 1da75 1da84
  1da9b-1da9f 1daa1-1daaf 1f3fb-1f3ff e0020-e007f e0100-e01ef
  """)

/// Scalars with another case or other properties, such as `isLetter`.
let swiftTextPropertyScalars = parseScalarRanges(
  """
  19b 264 295 363-36f 1dd3-1de6 4e24 4eac 4fe9 5006 62d0 6d1e 7695 79ed 920e 94a9 a7d3 a7d5 f882
  f89a-f89e f8a2-f8a7 f8b8 f8c1-f8d6 12038-12039 12079 12226 1222b 1230b 1230d 12399
  """)

private func parseScalarRanges(_ text: String) -> [ClosedRange<UInt32>] {
  text.split(whereSeparator: \.isWhitespace).compactMap { range in
    let ends = range.split(separator: "-").compactMap { UInt32($0, radix: 16) }
    return ends.first.map { $0...(ends.last ?? $0) }
  }
}
