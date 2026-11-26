///|
/// State of a single GBA DMA channel (DMA0–DMA3).
pub struct DmaChannel {
  mut sad : UInt32
  mut dad : UInt32
  mut cnt_l : UInt32
  mut cnt_h : UInt32
  mut int_src : UInt32
  mut int_dst : UInt32
  mut int_cnt : UInt32
  mut enabled : Bool
}

///|
pub fn DmaChannel::new() -> DmaChannel {
  {
    sad: 0U,
    dad: 0U,
    cnt_l: 0U,
    cnt_h: 0U,
    int_src: 0U,
    int_dst: 0U,
    int_cnt: 0U,
    enabled: false,
  }
}

///|
pub fn DmaChannel::reset(self : DmaChannel) -> Unit {
  self.sad = 0U
  self.dad = 0U
  self.cnt_l = 0U
  self.cnt_h = 0U
  self.int_src = 0U
  self.int_dst = 0U
  self.int_cnt = 0U
  self.enabled = false
}

///|
/// Execute a DMA transfer for channel `ch` (0..3) if enabled and matching `timing` (0=Imm, 1=VBlank, 2=HBlank).
/// Returns IRQ flag bit (`1 << (8 + ch)`) if IRQ should be raised, else 0.
pub fn run_dma_channel(bus : GbaBus, ch : Int32, timing : UInt32) -> UInt32 {
  let d = bus.dma[ch]
  if !d.enabled {
    return 0U
  }
  let start_timing = (d.cnt_h >> 12) & 3U
  if start_timing != timing {
    return 0U
  }
  let word32 = ((d.cnt_h >> 10) & 1U) != 0U
  let step : UInt32 = if word32 { 4U } else { 2U }
  let dst_ctrl = (d.cnt_h >> 5) & 3U
  let src_ctrl = (d.cnt_h >> 7) & 3U
  let repeat = ((d.cnt_h >> 9) & 1U) != 0U
  let irq = ((d.cnt_h >> 14) & 1U) != 0U

  let mut count = d.int_cnt
  if count == 0U {
    count = if ch == 3 { 0x10000U } else { 0x4000U }
  }
  let mut src = d.int_src
  let mut dst = d.int_dst

  for _i = 0U; _i < count; _i = _i + 1U {
    if word32 {
      let v = bus.read32(src & 0xFFFFFFFCU)
      bus.write32(dst & 0xFFFFFFFCU, v)
    } else {
      let v = bus.read16(src & 0xFFFFFFFEU)
      bus.write16(dst & 0xFFFFFFFEU, v)
    }
    match src_ctrl {
      0U => src = src + step
      1U => src = src - step
      _ => ()
    }
    match dst_ctrl {
      0U | 3U => dst = dst + step
      1U => dst = dst - step
      _ => ()
    }
  }

  d.int_src = src
  if dst_ctrl == 3U && repeat {
    d.int_dst = d.dad
  } else {
    d.int_dst = dst
  }

  if repeat && timing != 0U {
    d.int_cnt = d.cnt_l
  } else {
    d.enabled = false
    d.cnt_h = d.cnt_h & 0x7FFFU
  }

  if irq {
    1U << (8 + ch)
  } else {
    0U
  }
}

///|
/// Trigger all enabled DMA channels matching `timing`.
pub fn trigger_dma(bus : GbaBus, timing : UInt32) -> Unit {
  for ch = 0; ch < 4; ch = ch + 1 {
    let irq_bit = run_dma_channel(bus, ch, timing)
    if irq_bit != 0U {
      bus.irq_if = bus.irq_if | irq_bit
    }
  }
}
