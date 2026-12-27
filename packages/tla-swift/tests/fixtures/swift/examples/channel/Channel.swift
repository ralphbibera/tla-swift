enum Data {
  case d1, d2
}

var val: Data
var rdy: Bool
var ack: Bool = rdy

func send(data: Data) {
  if rdy != ack { return }
  val = data
  rdy = !rdy
}

func rcv() {
  if rdy == ack { return }
  ack = !ack
}
