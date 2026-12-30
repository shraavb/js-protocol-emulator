"""Host-side helpers: turn a program + config into the SPI transactions the chip expects.
Each transaction is (is_write, addr, data). Replay them from any SPI master (RP2350, FTDI, cocotb)."""

# register map (see docs/architecture.md)
REG_CTRL, REG_IRQ, REG_IMEM_A, REG_IMEM_LO, REG_IMEM_HI = 0x00, 0x01, 0x02, 0x03, 0x04
REG_CFG0, REG_TX0, REG_RX0, REG_ST0, REG_PMAP = 0x08, 0x18, 0x1C, 0x20, 0x30
REG_ID = 0x7E


def cfg_word(out_base=0, out_cnt=1, set_base=0, set_cnt=1, in_base=0, jmp_pin=0,
             out_shl=0, in_shl=0, autopull=0, autopush=0):
    return ((out_cnt & 0xF) | ((out_base & 7) << 4) | ((set_cnt & 0xF) << 8) | ((set_base & 7) << 12)
            | ((jmp_pin & 0xF) << 16) | ((in_base & 0xF) << 20) | (out_shl << 24) | (in_shl << 25)
            | (autopull << 26) | (autopush << 27))


def load_core(core, words, cfg):
    """Transactions to load a program + config into one core (core must be held in reset)."""
    t = [(1, REG_IMEM_A, core << 6)]
    for w in words:
        t += [(1, REG_IMEM_LO, w & 0xFF), (1, REG_IMEM_HI, w >> 8)]
    for k in range(4):
        t.append((1, REG_CFG0 + core * 4 + k, (cfg >> (8 * k)) & 0xFF))
    return t


def pinmap(pad, core, bit):
    """Drive physical output pad (1..15; pad 0 is host MISO) from core virtual port bit."""
    return (1, REG_PMAP + pad, 0x20 | (core << 3) | bit)


def run_cores(mask):
    return (1, REG_CTRL, mask & 0xF)


def hold_cores(mask):
    return (1, REG_CTRL, (mask & 0xF) << 4)


# I2C master command bytes (examples/i2c_master.asm)
I2C_START, I2C_WRITE, I2C_READ_ACK, I2C_READ_NACK, I2C_STOP = 0x00, 0x40, 0xBB, 0x91, 0xC0


def i2c_write_cmds(data):
    """Command stream for writing `data` (a list of bytes, address byte first) after a START."""
    out = [I2C_START]
    for b in data:
        out += [I2C_WRITE, b]
    return out
