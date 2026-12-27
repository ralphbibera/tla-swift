var big: Int = 0
var small: Int = 0

func fillSmallJug() {
  small = 3
}

func fillBigJug() {
  big = 5
}

func emptySmallJug() {
  small = 0
}

func emptyBigJug() {
  big = 0
}

func smallToBig() {
  let total = big + small
  big = total < 5 ? total : 5
  small = total - big
}

func bigToSmall() {
  let total = big + small
  small = total < 3 ? total : 3
  big = total - small
}

/// @always
func typeOK() -> Bool {
  return small >= 0 && small <= 3 && big >= 0 && big <= 5
}

/// @always
func notSolved() -> Bool {
  return big != 4
}
