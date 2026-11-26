///|
test "ppu: Mode 3 direct bitmap, VRAM 8-bit write quirk, and PPM/SVG export" {
  // Minimal ROM that loops forever: B . (0xEAFFFFFE)
  let rom = Bytes::from_array([b'\xFE', b'\xFF', b'\xFF', b'\xEA'])
  let gba = @moon-gba.Gba::new(rom)

  // Configure Mode 3 + BG2 enabled: DISPCNT = 0x0403
  gba.bus.write16(0x04000000U, 0x0403U)
  // Fill pixel (0, 0) with pure green (BGR555 = 0x03E0)
  gba.bus.write16(0x06000000U, 0x03E0U)
  // Verify GBA 8-bit write quirk to BG VRAM: writing 0x1F duplicates to 0x1F1F
  gba.bus.write8(0x06000002U, 0x1FU)
  assert_eq(gba.bus.read16(0x06000002U), 0x1F1FU)
  // Verify OAM ignores 8-bit writes
  gba.bus.write16(0x07000000U, 0x1234U)
  gba.bus.write8(0x07000000U, 0x99U)
  assert_eq(gba.bus.read16(0x07000000U), 0x1234U)

  gba.step_frame()
  let fb = gba.framebuffer()
  assert_eq(fb[0], b'\x00')
  assert_eq(fb[1], b'\xFF')
  assert_eq(fb[2], b'\x00')
  assert_eq(fb[3], b'\xFF')

  let ppm = gba.framebuffer_ppm()
  assert_eq(ppm.length(), 240 * 160 * 3 + 15)
  let svg = gba.render_palette_svg()
  assert_eq(svg.contains("moon-gba-palette"), true)
}

///|
test "dma and timer: immediate DMA3 transfer and timer cascade" {
  let rom = Bytes::from_array([b'\xFE', b'\xFF', b'\xFF', b'\xEA'])
  let gba = @moon-gba.Gba::new(rom)

  // Write pattern to EWRAM and DMA3-copy 4 words to IWRAM
  gba.bus.write32(0x02000000U, 0xDEADBEEFU)
  gba.bus.write32(0x02000004U, 0xCAFEBABEU)
  gba.bus.write32(0x040000D4U, 0x02000000U) // DMA3SAD
  gba.bus.write32(0x040000D8U, 0x03000100U) // DMA3DAD
  gba.bus.write16(0x040000DCU, 2U) // DMA3CNT_L = 2 words
  gba.bus.write16(0x040000DEU, 0x8400U) // Enable + 32-bit Immediate
  assert_eq(gba.bus.read32(0x03000100U), 0xDEADBEEFU)
  assert_eq(gba.bus.read32(0x03000104U), 0xCAFEBABEU)

  // Timer 0 reload=0xFFFE, prescaler=1, enable=1; Timer 1 cascade
  gba.bus.write16(0x04000100U, 0xFFFEU)
  gba.bus.write16(0x04000102U, 0x0080U)
  gba.bus.write16(0x04000104U, 0x0000U)
  gba.bus.write16(0x04000106U, 0x0084U)
  @moon-gba.tick_timers(gba.bus, 10)
  assert_eq(gba.bus.read16(0x04000104U), 5U)
}
