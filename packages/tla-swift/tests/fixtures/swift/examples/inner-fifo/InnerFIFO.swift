enum Message {
  case m1, m2, m3
}

var inputVal: Message
var inputRdy: Bool
var inputAck: Bool = inputRdy
var outputVal: Message
var outputRdy: Bool
var outputAck: Bool = outputRdy
var q: [Message] = []

func sSend(_ msg: Message) {
  if inputRdy != inputAck { return }
  inputVal = msg
  inputRdy = !inputRdy
}

func bufRcv() {
  if inputRdy == inputAck { return }
  inputAck = !inputAck
  q.append(inputVal)
}

func bufSend() {
  if q.isEmpty || outputRdy != outputAck { return }
  outputVal = q[0]
  outputRdy = !outputRdy
  q.removeFirst()
}

func rRcv() {
  if outputRdy == outputAck { return }
  outputAck = !outputAck
}

/// @constraint
func qConstraint() -> Bool {
  return q.count <= 3
}
