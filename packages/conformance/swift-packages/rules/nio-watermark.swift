/// @always @public @skipsCrashes
func strategyIsUnharmed(_ s: NIOAsyncSequenceProducerBackPressureStrategies.HighLowWatermark) -> Bool {
  var copy = s
  return !copy.didYield(bufferDepth: 100)
}
