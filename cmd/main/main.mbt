///|
fn parse_int(s : String, fallback : Int32) -> Int32 {
  let mut acc = 0
  let mut any = false
  for ch in s {
    let c = ch.to_int()
    if c >= '0'.to_int() && c <= '9'.to_int() {
      acc = acc * 10 + (c - '0'.to_int())
      any = true
    } else {
      return fallback
    }
  }
  if any {
    acc
  } else {
    fallback
  }
}

///|
async fn cmd_run(args : Array[String]) -> Unit {
  if args.length() < 3 {
    println(
      "Usage: moon-gba run <rom.gba> [--frames N] [--ppm out.ppm] [--svg out.svg]",
    )
    return
  }
  let rom_path = args[2]
  let mut frames = 10
  let mut ppm_out = ""
  let mut svg_out = ""
  let mut i = 3
  while i < args.length() {
    match args[i] {
      "--frames" =>
        if i + 1 < args.length() {
          frames = parse_int(args[i + 1], 10)
          i += 2
        } else {
          i += 1
        }
      "--ppm" =>
        if i + 1 < args.length() {
          ppm_out = args[i + 1]
          i += 2
        } else {
          i += 1
        }
      "--svg" =>
        if i + 1 < args.length() {
          svg_out = args[i + 1]
          i += 2
        } else {
          i += 1
        }
      _ => i += 1
    }
  }
  let rom = @fs.read_file(rom_path).binary()
  let gba = @gba.Gba::new(rom)
  gba.run_frames(frames)
  if ppm_out.length() > 0 {
    @fs.write_file(ppm_out, gba.framebuffer_ppm(), create_mode=CreateOrTruncate)
  }
  if svg_out.length() > 0 {
    @fs.write_file(
      svg_out,
      gba.render_palette_svg(),
      create_mode=CreateOrTruncate,
    )
  }
  let (avg_r, avg_g, avg_b, non_black) = gba.framebuffer_stats()
  let regs : Array[Json] = []
  for r = 0; r < 16; r = r + 1 {
    regs.push(@json.ToJson::to_json(gba.cpu.r[r].to_int64()))
  }
  let disasm_lines : Array[Json] = []
  for line in gba.disassemble_around_pc(6) {
    disasm_lines.push(@json.ToJson::to_json(line))
  }
  let out = Json::object({
    "title": @json.ToJson::to_json(gba.rom_title()),
    "frames": @json.ToJson::to_json(frames),
    "cycles": @json.ToJson::to_json(gba.cpu.cycles.reinterpret_as_int64()),
    "pc": @json.ToJson::to_json("0x\{@gba.hex32(gba.cpu.pc())}"),
    "cpsr": @json.ToJson::to_json("0x\{@gba.hex32(gba.cpu.cpsr)}"),
    "thumb": @json.ToJson::to_json(gba.cpu.is_thumb()),
    "r12": @json.ToJson::to_json(gba.cpu.r[12].to_int64()),
    "regs": Json::array(regs),
    "dispcnt": @json.ToJson::to_json("0x\{@gba.hex16(gba.bus.ppu.dispcnt)}"),
    "avg_rgb": Json::array([
      @json.ToJson::to_json(avg_r),
      @json.ToJson::to_json(avg_g),
      @json.ToJson::to_json(avg_b),
    ]),
    "non_black_pixels": @json.ToJson::to_json(non_black),
    "disasm": Json::array(disasm_lines),
  })
  println(out.stringify())
}

///|
async fn cmd_disasm(args : Array[String]) -> Unit {
  if args.length() < 3 {
    println(
      "Usage: moon-gba disasm <rom.gba> [--offset N] [--count N] [--thumb]",
    )
    return
  }
  let rom_path = args[2]
  let mut offset = 0
  let mut count = 16
  let mut thumb = false
  let mut i = 3
  while i < args.length() {
    match args[i] {
      "--offset" =>
        if i + 1 < args.length() {
          offset = parse_int(args[i + 1], 0)
          i += 2
        } else {
          i += 1
        }
      "--count" =>
        if i + 1 < args.length() {
          count = parse_int(args[i + 1], 16)
          i += 2
        } else {
          i += 1
        }
      "--thumb" => {
        thumb = true
        i += 1
      }
      _ => i += 1
    }
  }
  let rom = @fs.read_file(rom_path).binary()
  let gba = @gba.Gba::new(rom)
  let step : UInt32 = if thumb { 2U } else { 4U }
  let base = 0x08000000U + offset.reinterpret_as_uint()
  for k = 0; k < count; k = k + 1 {
    let addr = base + k.reinterpret_as_uint() * step
    if thumb {
      let op = gba.bus.read16(addr)
      println(
        "0x\{@gba.hex32(addr)}: \{@gba.hex16(op)}  \{@gba.disassemble_thumb(op, addr)}",
      )
    } else {
      let op = gba.bus.read32(addr)
      println(
        "0x\{@gba.hex32(addr)}: \{@gba.hex32(op)}  \{@gba.disassemble_arm(op, addr)}",
      )
    }
  }
}

///|
async fn main {
  let _ = @async.pause
  let args = @env.args()
  if args.length() < 2 {
    println("moon-gba CLI — Pure-MoonBit 32-bit ARM7TDMI GBA Emulator")
    println("Commands:")
    println("  run <rom.gba> [--frames N] [--ppm out.ppm] [--svg out.svg]")
    println("  disasm <rom.gba> [--offset N] [--count N] [--thumb]")
    return
  }
  match args[1] {
    "run" => cmd_run(args)
    "disasm" => cmd_disasm(args)
    _ => println("Unknown command: \{args[1]}")
  }
}
