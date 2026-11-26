///|
let active_gba : Ref[@gba.Gba?] = { val: None, }

///|
fn parse_hex_rom(hex : String) -> Bytes {
  let n = hex.length() / 2
  let arr = FixedArray::make(n, b'\x00')
  fn nib(ch : Int32) -> Int32 {
    if ch >= '0'.to_int() && ch <= '9'.to_int() {
      ch - '0'.to_int()
    } else if ch >= 'a'.to_int() && ch <= 'f'.to_int() {
      ch - 'a'.to_int() + 10
    } else if ch >= 'A'.to_int() && ch <= 'F'.to_int() {
      ch - 'A'.to_int() + 10
    } else {
      0
    }
  }

  for i = 0; i < n; i = i + 1 {
    let hi = nib(hex[i * 2].to_int())
    let lo = nib(hex[i * 2 + 1].to_int())
    arr[i] = ((hi << 4) | lo).to_byte()
  }
  Bytes::from_array(arr)
}

///|
pub fn load_rom_hex(hex : String) -> Unit {
  let rom = parse_hex_rom(hex)
  active_gba.val = Some(@gba.Gba::new(rom))
}

///|
pub fn reset_console() -> Unit {
  match active_gba.val {
    Some(gba) => gba.reset()
    None => ()
  }
}

///|
pub fn step_frame() -> Unit {
  match active_gba.val {
    Some(gba) => gba.step_frame()
    None => ()
  }
}

///|
pub fn step_instr() -> Unit {
  match active_gba.val {
    Some(gba) => {
      let _ = gba.step()
    }
    None => ()
  }
}

///|
pub fn set_key(key : Int32, pressed : Bool) -> Unit {
  match active_gba.val {
    Some(gba) => gba.set_key(key, pressed)
    None => ()
  }
}

///|
pub fn set_layer_mask(mask : Int32) -> Unit {
  match active_gba.val {
    Some(gba) => gba.set_layer_mask(mask.reinterpret_as_uint())
    None => ()
  }
}

///|
pub fn framebuffer_ref() -> FixedArray[Byte] {
  match active_gba.val {
    Some(gba) => gba.framebuffer()
    None => FixedArray::make(240 * 160 * 4, b'\x00')
  }
}

///|
pub fn state_json() -> String {
  match active_gba.val {
    None => "{\"loaded\":false}"
    Some(gba) => {
      let regs : Array[Json] = []
      for i = 0; i < 16; i = i + 1 {
        regs.push(@json.ToJson::to_json("0x\{@gba.hex32(gba.cpu.r[i])}"))
      }
      let disasm : Array[Json] = []
      for line in gba.disassemble_around_pc(10) {
        disasm.push(@json.ToJson::to_json(line))
      }
      let mode_name = match gba.cpu.mode() {
        0x10U => "USR"
        0x11U => "FIQ"
        0x12U => "IRQ"
        0x13U => "SVC"
        0x17U => "ABT"
        0x1BU => "UND"
        0x1FU => "SYS"
        _ => "UNK"
      }
      let (avg_r, avg_g, avg_b, non_black) = gba.framebuffer_stats()
      Json::object({
        "loaded": @json.ToJson::to_json(true),
        "title": @json.ToJson::to_json(gba.rom_title()),
        "pc": @json.ToJson::to_json("0x\{@gba.hex32(gba.cpu.pc())}"),
        "cpsr": @json.ToJson::to_json("0x\{@gba.hex32(gba.cpu.cpsr)}"),
        "thumb": @json.ToJson::to_json(gba.cpu.is_thumb()),
        "mode": @json.ToJson::to_json(mode_name),
        "flags": Json::object({
          "N": @json.ToJson::to_json(gba.cpu.flag_n()),
          "Z": @json.ToJson::to_json(gba.cpu.flag_z()),
          "C": @json.ToJson::to_json(gba.cpu.flag_c()),
          "V": @json.ToJson::to_json(gba.cpu.flag_v()),
          "I": @json.ToJson::to_json((gba.cpu.cpsr & @gba.FLAG_I) != 0U),
          "F": @json.ToJson::to_json((gba.cpu.cpsr & @gba.FLAG_F) != 0U),
          "T": @json.ToJson::to_json(gba.cpu.is_thumb()),
        }),
        "regs": Json::array(regs),
        "dispcnt": @json.ToJson::to_json("0x\{@gba.hex16(gba.bus.ppu.dispcnt)}"),
        "bg_mode": @json.ToJson::to_json(
          (gba.bus.ppu.dispcnt & 7U).reinterpret_as_int(),
        ),
        "vcount": @json.ToJson::to_json(gba.bus.ppu.vcount.reinterpret_as_int()),
        "frames": @json.ToJson::to_json(
          gba.bus.ppu.frame_count.reinterpret_as_int64(),
        ),
        "cycles": @json.ToJson::to_json(gba.cpu.cycles.reinterpret_as_int64()),
        "non_black": @json.ToJson::to_json(non_black),
        "avg_rgb": Json::array([
          @json.ToJson::to_json(avg_r),
          @json.ToJson::to_json(avg_g),
          @json.ToJson::to_json(avg_b),
        ]),
        "disasm": Json::array(disasm),
        "palette_svg": @json.ToJson::to_json(gba.render_palette_svg()),
      }).stringify()
    }
  }
}

///|
extern "js" fn register_browser_api(
  load_fn : (String) -> Unit,
  reset_fn : () -> Unit,
  frame_fn : () -> Unit,
  instr_fn : () -> Unit,
  key_fn : (Int32, Bool) -> Unit,
  layer_fn : (Int32) -> Unit,
  fb_fn : () -> FixedArray[Byte],
  state_fn : () -> String,
) -> Unit =
  #|(loadFn, resetFn, frameFn, instrFn, keyFn, layerFn, fbFn, stateFn) => {
  #|  const bytesToHex = (u8) => {
  #|    const hex = new Array(u8.length);
  #|    for (let i = 0; i < u8.length; i++) {
  #|      hex[i] = u8[i].toString(16).padStart(2, '0');
  #|    }
  #|    return hex.join('');
  #|  };
  #|  globalThis.MoonGba = {
  #|    loadRomBytes: (u8) => loadFn(bytesToHex(u8)),
  #|    loadRomHex: (hex) => loadFn(hex),
  #|    reset: () => resetFn(),
  #|    stepFrame: () => frameFn(),
  #|    stepInstr: () => instrFn(),
  #|    setKey: (k, pressed) => keyFn(k | 0, !!pressed),
  #|    setLayerMask: (mask) => layerFn(mask | 0),
  #|    getFramebuffer: () => fbFn(),
  #|    getState: () => JSON.parse(stateFn()),
  #|  };
  #|}

///|
fn main {
  register_browser_api(
    load_rom_hex, reset_console, step_frame, step_instr, set_key, set_layer_mask,
    framebuffer_ref, state_json,
  )
}
