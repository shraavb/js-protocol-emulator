# SPDX-License-Identifier: Apache-2.0
import os
import sys

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, RisingEdge

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "tools"))
from pe_asm import assemble  # noqa: E402
import pe_host as H  # noqa: E402
import pe_spi  # noqa: E402

EX = os.path.join(os.path.dirname(__file__), "..", "examples")
HALF = 8  # host SPI half period in clk cycles (sclk = clk/16)


def prog(name):
    with open(os.path.join(EX, name)) as f:
        return assemble(f.read())


class Host:
    """Bit-banged SPI master on ui_in[0]=SCLK ui_in[1]=MOSI ui_in[2]=CS_N."""

    def __init__(self, dut):
        self.dut = dut
        self.ui = 0x04  # CS_N high
        self.extra = 0  # other ui_in bits (protocol inputs)

    def _drive(self, sclk, mosi, cs):
        self.ui = (self.ui & ~0x07) | sclk | (mosi << 1) | (cs << 2)
        self.dut.ui_in.value = self.ui | self.extra

    async def xfer(self, wr, addr, data=0):
        dut = self.dut
        cmd = ((1 if wr else 0) << 7) | addr
        val = (cmd << 8) | data
        miso = 0
        self._drive(0, 0, 0)
        await ClockCycles(dut.clk, HALF)
        for i in range(16):
            bit = (val >> (15 - i)) & 1
            self._drive(0, bit, 0)
            await ClockCycles(dut.clk, HALF)
            self._drive(1, bit, 0)
            await ClockCycles(dut.clk, HALF // 2)
            if i >= 8:
                miso = (miso << 1) | (int(dut.uo_out.value) & 1)
            await ClockCycles(dut.clk, HALF - HALF // 2)
        self._drive(0, 0, 0)
        await ClockCycles(dut.clk, HALF)
        self._drive(0, 0, 1)
        await ClockCycles(dut.clk, HALF)
        return miso

    async def write(self, addr, data):
        await self.xfer(1, addr, data)

    async def read(self, addr):
        return await self.xfer(0, addr)

    async def play(self, trans):
        for wr, addr, data in trans:
            await self.xfer(wr, addr, data)


async def start(dut):
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    dut.ena.value = 1
    dut.ui_in.value = 0x04
    dut.uio_in.value = 0
    dut.rst_n.value = 0
    await ClockCycles(dut.clk, 10)
    dut.rst_n.value = 1
    await ClockCycles(dut.clk, 5)
    return Host(dut)


@cocotb.test()
async def test_id_and_regs(dut):
    h = await start(dut)
    assert await h.read(H.REG_ID) == 0x5E
    await h.write(H.REG_IRQ, 0x0A)
    assert await h.read(H.REG_IRQ) == 0x0A
    await h.write(H.REG_PMAP + 3, 0x2A)
    assert await h.read(H.REG_PMAP + 3) == 0x2A


@cocotb.test()
async def test_uart_spi_concurrent(dut):
    h = await start(dut)
    # hold all cores, load three programs
    await h.play([H.hold_cores(0xF)])
    # core0: UART TX on virtual bit0 -> pad 4 (uo_out[4])
    await h.play(H.load_core(0, prog("uart_tx.asm"), H.cfg_word(set_base=0, set_cnt=1, out_base=0)))
    # core1: SPI master, mode 0. SCK/CS_N/MOSI -> pads 1,2,3. MISO = ui_in[4] (loopback from MOSI)
    await h.play(H.load_core(1, prog("spi_master.asm"),
                             H.cfg_word(set_base=0, set_cnt=2, out_base=2, out_cnt=1, out_shl=1, in_shl=1,
                                        autopush=1, in_base=4)))
    # core2: UART RX on ui_in[5]  (loopback from the UART TX pad)
    await h.play(H.load_core(2, prog("uart_rx.asm"), H.cfg_word(in_base=5, autopush=1)))
    await h.play([H.pinmap(4, 0, 0), H.pinmap(1, 1, 0), H.pinmap(2, 1, 1), H.pinmap(3, 1, 2)])  # SCK, CS_N, MOSI
    await h.play([H.hold_cores(0x0), H.run_cores(0x0)])
    # concurrent monitor: loop UART TX (uo_out[4]) -> ui_in[5], SPI MOSI (uo_out[3]) -> ui_in[4], count SCK edges
    stats = {"sck_edges": 0}

    async def monitor():
        prev = 0
        while True:
            await RisingEdge(dut.clk)
            uo = int(dut.uo_out.value)
            h.extra = (((uo >> 4) & 1) << 5) | (((uo >> 3) & 1) << 4)
            dut.ui_in.value = h.ui | h.extra
            sck = (uo >> 1) & 1
            if sck and not prev:
                stats["sck_edges"] += 1
            prev = sck

    mon = cocotb.start_soon(monitor())
    # push data, then start cores 0,1,2
    await h.write(H.REG_TX0 + 0, 0xA5)
    await h.write(H.REG_TX0 + 1, 0x3C)
    await h.write(H.REG_TX0 + 0, 0x7E)
    await h.write(H.REG_CTRL, 0x07)
    await ClockCycles(dut.clk, 6000)
    sck_edges = stats["sck_edges"]
    # reads happen after the run (SPI host is idle now, clock the host manually)
    st0 = await h.read(H.REG_ST0 + 0)
    st1 = await h.read(H.REG_ST0 + 1)
    st2 = await h.read(H.REG_ST0 + 2)
    dut._log.info(f"status c0={st0:#x} c1={st1:#x} c2={st2:#x} sck_rising_edges={sck_edges}")
    rx2 = []
    for _ in range(2):
        rx2.append(await h.read(H.REG_RX0 + 2))
    rx1 = await h.read(H.REG_RX0 + 1)
    dut._log.info(f"uart rx got {[hex(v) for v in rx2]}, spi rx got {rx1:#x}")
    assert sck_edges == 8, f"SPI master should have clocked exactly 8 bits, got {sck_edges}"
    assert rx1 == 0x3C, f"SPI loopback mismatch: {rx1:#x}"
    assert rx2[0] == 0xA5 and rx2[1] == 0x7E, f"UART loopback mismatch: {rx2}"


class I2CTarget:
    """Open-drain I2C target model: ACKs `addr7`, collects written bytes, serves reads from `tx_data`."""

    def __init__(self, dut, addr7, tx_data=()):
        self.dut, self.addr7 = dut, addr7
        self.txq = list(tx_data)
        self.received, self.events = [], []
        self.tgt_low = 0

    def lines(self):
        try:
            oe, out = int(self.dut.uio_oe.value), int(self.dut.uio_out.value)
        except ValueError:
            oe, out = 0, 0xFF
        scl = 0 if (oe & 1) and not (out & 1) else 1
        sda = 0 if ((oe & 2) and not (out & 2)) or self.tgt_low else 1
        return scl, sda

    async def run(self):
        scl_p = sda_p = 1
        mode, nxt, bits, shift, acking = "idle", "idle", 0, 0, False
        phase, txbyte, master_ack = "data", 0, False
        while True:
            await RisingEdge(self.dut.clk)
            scl, sda = self.lines()
            if scl and scl_p and sda_p and not sda:                  # START
                self.events.append("S")
                mode, bits, shift, acking = "addr", 0, 0, False
                self.tgt_low = 0
            elif scl and scl_p and not sda_p and sda:                # STOP
                self.events.append("P")
                mode, self.tgt_low = "idle", 0
            elif scl and not scl_p:                                  # SCL rising
                if mode in ("addr", "rx") and not acking and bits < 8:
                    shift = (shift << 1) | sda
                    bits += 1
                elif mode == "tx":
                    if phase == "data":
                        bits += 1
                    else:
                        master_ack = (sda == 0)
            elif not scl and scl_p:                                  # SCL falling
                if mode in ("addr", "rx"):
                    if acking:
                        self.tgt_low, acking, bits, shift = 0, False, 0, 0
                        mode = nxt
                        if mode == "tx":                             # first data bit goes out now
                            txbyte, bits, phase = self.txq.pop(0), 0, "data"
                            self.tgt_low = int(not (txbyte >> 7) & 1)
                    elif bits == 8:
                        self.received.append(shift)
                        ok = mode == "rx" or (shift >> 1 == self.addr7)
                        if mode == "addr":
                            nxt = "tx" if shift & 1 else "rx"
                        if ok:
                            self.tgt_low, acking = 1, True
                        else:
                            mode = "idle"
                elif mode == "tx":
                    if phase == "data" and bits < 8:
                        self.tgt_low = int(not (txbyte >> (7 - bits)) & 1)
                    elif phase == "data":                            # 8 bits done: ACK clock starts
                        self.tgt_low, phase = 0, "ack"
                    else:                                            # ACK clock finished
                        if master_ack and self.txq:
                            txbyte, bits, phase = self.txq.pop(0), 0, "data"
                            self.tgt_low = int(not (txbyte >> 7) & 1)
                        else:
                            mode, self.tgt_low = "idle", 0
            self.dut.uio_in.value = scl | (self.lines()[1] << 1)
            scl_p, sda_p = scl, sda


class I2CMaster:
    """Bit-banging I2C master model that drives uio_in[1:0] and watches the chip's open-drain outputs."""

    def __init__(self, dut, q=12):
        self.dut, self.q = dut, q
        self.scl = self.sda = 1

    def tgt_low(self):
        try:
            oe, out = int(self.dut.uio_oe.value), int(self.dut.uio_out.value)
        except ValueError:
            return 0
        return 1 if (oe & 2) and not (out & 2) else 0

    def sda_line(self):
        return 0 if (not self.sda or self.tgt_low()) else 1

    async def pump(self):
        while True:
            await RisingEdge(self.dut.clk)
            self.dut.uio_in.value = self.scl | (self.sda_line() << 1)

    async def wait(self, n=1):
        await ClockCycles(self.dut.clk, self.q * n)

    async def start(self):
        self.sda = 1; self.scl = 1; await self.wait()
        self.sda = 0; await self.wait()
        self.scl = 0; await self.wait()

    async def stop(self):
        self.sda = 0; await self.wait()
        self.scl = 1; await self.wait()
        self.sda = 1; await self.wait(2)

    async def write_byte(self, b):
        for i in range(8):
            self.sda = (b >> (7 - i)) & 1
            await self.wait()
            self.scl = 1; await self.wait(2)
            self.scl = 0; await self.wait()
        self.sda = 1
        await self.wait()
        self.scl = 1; await self.wait()
        ack = not self.sda_line()
        await self.wait()
        self.scl = 0; await self.wait()
        return ack

    async def read_byte(self, ack):
        v = 0
        self.sda = 1
        for _ in range(8):
            await self.wait()
            self.scl = 1; await self.wait()
            v = (v << 1) | self.sda_line()
            await self.wait()
            self.scl = 0
        self.sda = 0 if ack else 1
        await self.wait()
        self.scl = 1; await self.wait(2)
        self.scl = 0; await self.wait()
        self.sda = 1
        return v


async def feed(h, core, data):
    """Write bytes into a core's TX FIFO, waiting while it is full."""
    for b in data:
        while (await h.read(H.REG_ST0 + core)) & 0x02:
            pass
        await h.write(H.REG_TX0 + core, b)


async def collect(h, core, n, timeout=200):
    """Read n bytes from a core's RX FIFO, waiting for each to arrive."""
    out = []
    for _ in range(n):
        for _ in range(timeout):
            if not (await h.read(H.REG_ST0 + core)) & 0x04:
                break
        else:
            raise AssertionError(f"RX FIFO of core {core} stayed empty after {len(out)} bytes")
        out.append(await h.read(H.REG_RX0 + core))
    return out


async def i2c_master_setup(h):
    await h.play([H.hold_cores(0xF)])
    await h.play(H.load_core(0, prog("i2c_master.asm"),
                             H.cfg_word(set_base=0, set_cnt=2, out_shl=1, in_shl=1, autopush=1, in_base=9)))
    await h.play([H.pinmap(8, 0, 0), H.pinmap(9, 0, 1)])   # SCL -> uio[0], SDA -> uio[1]
    await h.play([H.hold_cores(0x0)])
    await h.write(H.REG_CTRL, 0x01)


@cocotb.test()
async def test_i2c_master_write(dut):
    h = await start(dut)
    tgt = I2CTarget(dut, 0x50)
    cocotb.start_soon(tgt.run())
    await i2c_master_setup(h)
    # write 0x3C to address 0x50: ACK, ACK;  then a wrong address 0x51: NACK
    await feed(h, 0, H.i2c_write_cmds([0xA0, 0x3C]) + [H.I2C_STOP])
    acks1 = await collect(h, 0, 2)
    await feed(h, 0, H.i2c_write_cmds([0xA2]) + [H.I2C_STOP])
    acks2 = await collect(h, 0, 1)
    dut._log.info(f"target saw {[hex(v) for v in tgt.received]} events={tgt.events} acks1={acks1} acks2={acks2}")
    assert tgt.received == [0xA0, 0x3C, 0xA2], tgt.received
    assert tgt.events == ["S", "P", "S", "P"], tgt.events
    assert acks1 == [0, 0], acks1
    assert acks2 == [1], acks2


@cocotb.test()
async def test_i2c_master_read(dut):
    h = await start(dut)
    tgt = I2CTarget(dut, 0x50, tx_data=[0x5A, 0xC3, 0x77])
    cocotb.start_soon(tgt.run())
    await i2c_master_setup(h)
    # plain read of two bytes (ACK the first, NACK the last)
    await feed(h, 0, [H.I2C_START, H.I2C_WRITE, 0xA1, H.I2C_READ_ACK, H.I2C_READ_NACK, H.I2C_STOP])
    rx = await collect(h, 0, 3)
    assert rx == [0, 0x5A, 0xC3], [hex(v) for v in rx]
    # register read: write the pointer, repeated START, read one byte
    await feed(h, 0, H.i2c_write_cmds([0xA0, 0x07]) + [H.I2C_START, H.I2C_WRITE, 0xA1, H.I2C_READ_NACK, H.I2C_STOP])
    rx = await collect(h, 0, 4)
    dut._log.info(f"events={tgt.events} received={[hex(v) for v in tgt.received]} rx={[hex(v) for v in rx]}")
    assert rx == [0, 0, 0, 0x77], [hex(v) for v in rx]
    assert tgt.events == ["S", "P", "S", "S", "P"], tgt.events
    assert tgt.received == [0xA1, 0xA0, 0x07, 0xA1], [hex(v) for v in tgt.received]


async def i2c_target_setup(h, tx):
    await h.play([H.hold_cores(0xF)])
    await h.play(H.load_core(0, prog("i2c_target.asm"),
                             H.cfg_word(set_base=0, set_cnt=1, out_base=0, out_cnt=1, in_shl=1, in_base=9, jmp_pin=8)))
    await h.play([H.pinmap(9, 0, 0)])                       # virtual bit0 = SDA -> uio[1]
    await h.play([H.hold_cores(0x0)])
    for b in tx:
        await h.write(H.REG_TX0 + 0, b)
    await h.write(H.REG_CTRL, 0x01)


@cocotb.test()
async def test_i2c_target(dut):
    h = await start(dut)
    m = I2CMaster(dut)
    cocotb.start_soon(m.pump())
    await i2c_target_setup(h, [0x5A, 0xC3])
    await ClockCycles(dut.clk, 20)
    # write two bytes to 0x50: all ACKed, data lands in the RX FIFO
    await m.start()
    acks = [await m.write_byte(0xA0), await m.write_byte(0x11), await m.write_byte(0x22)]
    await m.stop()
    assert acks == [True, True, True], acks
    assert await collect(h, 0, 2) == [0x11, 0x22]
    # another address is ignored: no ACK
    await m.start()
    assert not await m.write_byte(0xA2)
    await m.stop()
    # read two bytes from the TX FIFO (ACK, then NACK)
    await m.start()
    assert await m.write_byte(0xA1)
    got = [await m.read_byte(True), await m.read_byte(False)]
    await m.stop()
    assert got == [0x5A, 0xC3], [hex(v) for v in got]
    # write 0x33 with a repeated START into a read (no STOP between): the TX FIFO is empty now, so refill it
    await h.write(H.REG_TX0 + 0, 0x99)
    await m.start()
    assert await m.write_byte(0xA0) and await m.write_byte(0x33)
    await m.start()                                          # repeated START
    assert await m.write_byte(0xA1)
    assert await m.read_byte(False) == 0x99
    await m.stop()
    assert await collect(h, 0, 1) == [0x33]


def prog_defs(name, defines):
    with open(os.path.join(EX, name)) as f:
        return assemble(f.read(), defines=defines)


class SpiSlaveModel:
    """Mode-aware SPI target for testing the master: SCK=uo[1], CS_N=uo[2], MOSI=uo[3]; MISO is ui_in[4]."""

    def __init__(self, dut, h, mode, responses):
        self.dut, self.h = dut, h
        self.cpol, self.cpha = mode >> 1, mode & 1
        self.resp = list(responses)
        self.received, self.problems = [], []

    def miso(self, v):
        self.h.extra = (self.h.extra & ~0x10) | (v << 4)
        self.dut.ui_in.value = self.h.ui | self.h.extra

    async def run(self):
        prev_sck, prev_cs = self.cpol, 1
        active, idx, nsamp, rx, tx = False, 0, 0, 0, 0
        while True:
            await RisingEdge(self.dut.clk)
            uo = int(self.dut.uo_out.value)
            sck, cs, mosi = (uo >> 1) & 1, (uo >> 2) & 1, (uo >> 3) & 1
            if prev_cs and not cs:                         # CS_N asserted
                if sck != self.cpol:
                    self.problems.append("SCK not idle at CS assert")
                active, idx, nsamp, rx = True, 0, 0, 0
                tx = self.resp.pop(0) if self.resp else 0xFF
                if self.cpha == 0:
                    self.miso((tx >> 7) & 1)
                    idx = 1
            elif not prev_cs and cs:                       # CS_N released
                if sck != self.cpol:
                    self.problems.append("SCK not idle at CS release")
                if nsamp != 8:
                    self.problems.append(f"{nsamp} sample edges in frame")
                self.received.append(rx)
                active = False
            elif active and sck != prev_sck:
                leading = sck != self.cpol
                sample_edge = leading if self.cpha == 0 else not leading
                if sample_edge:
                    rx = ((rx << 1) | mosi) & 0xFF
                    nsamp += 1
                else:                                      # shift edge: next response bit
                    if idx < 8:
                        self.miso((tx >> (7 - idx)) & 1)
                    idx += 1
            prev_sck, prev_cs = sck, cs


async def spi_master_run(dut, h, mode, tx_bytes, responses, expect_rx):
    slave = SpiSlaveModel(dut, h, mode, responses)
    await h.play([H.hold_cores(0xF)])
    await h.play(H.load_core(0, prog_defs("spi_master.asm", pe_spi.master_defines(mode)),
                             H.cfg_word(set_base=0, set_cnt=2, out_base=2, out_cnt=1, out_shl=1, in_shl=1,
                                        autopush=1, in_base=4)))
    await h.play([H.hold_cores(0x0)])
    await h.write(H.REG_CTRL, 0x01)                         # core parks at `pull block` with CS_N high
    await h.play([H.pinmap(1, 0, 0), H.pinmap(2, 0, 1), H.pinmap(3, 0, 2)])   # SCK, CS_N, MOSI: map after start,
    task = cocotb.start_soon(slave.run())                   # an unmapped pad reads 0 (CS_N low), so only watch from here
    await ClockCycles(dut.clk, 4)
    for b in tx_bytes:
        await h.write(H.REG_TX0 + 0, b)
    rx = await collect(h, 0, len(tx_bytes))
    await ClockCycles(dut.clk, 40)
    task.cancel()
    dut._log.info(f"mode {mode}: slave got {[hex(v) for v in slave.received]} master got {[hex(v) for v in rx]}")
    assert not slave.problems, (mode, slave.problems)
    assert slave.received == tx_bytes, (mode, slave.received)
    assert rx == expect_rx, (mode, rx)


@cocotb.test()
async def test_spi_master_modes(dut):
    h = await start(dut)
    for mode in range(4):
        await spi_master_run(dut, h, mode, [0xA5, 0x0F, 0x81], [0x3C, 0xC3, 0x5A], [0x3C, 0xC3, 0x5A])


class SpiMasterModel:
    """Mode-aware SPI master for testing the target: SCK=ui[3], MOSI=ui[4], CS_N=ui[5]; MISO is uio_out[0]."""

    def __init__(self, dut, h, mode, half=8):
        self.dut, self.h, self.half = dut, h, half
        self.cpol, self.cpha = mode >> 1, mode & 1
        self.sck, self.mosi, self.cs = self.cpol, 0, 1
        self.apply()

    def apply(self):
        self.h.extra = (self.h.extra & ~0x38) | (self.sck << 3) | (self.mosi << 4) | (self.cs << 5)
        self.dut.ui_in.value = self.h.ui | self.h.extra

    def miso(self):
        oe, out = int(self.dut.uio_oe.value), int(self.dut.uio_out.value)
        return (out & 1) if (oe & 1) else None

    async def wait(self, n=1):
        await ClockCycles(self.dut.clk, self.half * n)

    async def xfer(self, tx):
        act = self.cpol ^ 1
        assert self.miso() is None, f"MISO must be released while CS_N is high (mode {self.cpol*2+self.cpha}, oe={int(self.dut.uio_oe.value):#x} out={int(self.dut.uio_out.value):#x})"
        self.cs = 0
        self.apply()
        await self.wait(2)
        assert self.miso() is not None, "MISO must be driven while CS_N is low"
        rx = 0
        for i in range(8):
            bit = (tx >> (7 - i)) & 1
            if self.cpha == 0:
                self.mosi = bit
                self.apply()
                await self.wait()
                self.sck = act                              # leading edge: both sides sample
                self.apply()
                await self.wait()
                rx = (rx << 1) | self.miso()
                self.sck = self.cpol                        # trailing edge: both sides shift
                self.apply()
            else:
                self.sck = act                              # leading edge: both sides shift
                self.mosi = bit
                self.apply()
                await self.wait()
                rx = (rx << 1) | self.miso()
                self.sck = self.cpol                        # trailing edge: both sides sample
                self.apply()
                await self.wait()
        await self.wait()
        self.cs = 1
        self.mosi = 0
        self.apply()
        await self.wait(2)
        return rx


@cocotb.test()
async def test_spi_target_modes(dut):
    h = await start(dut)
    for mode in range(4):
        m = SpiMasterModel(dut, h, mode)                   # drives CS_N high and SCK idle before the core starts
        await h.play([H.hold_cores(0xF)])
        await h.play(H.load_core(0, prog_defs(pe_spi.slave_file(mode), pe_spi.slave_defines(mode)),
                                 H.cfg_word(set_base=0, set_cnt=1, out_base=0, out_cnt=1, out_shl=1, in_shl=1,
                                            autopush=1, in_base=4)))
        await h.play([H.pinmap(8, 0, 0)])                  # MISO -> uio[0] (released by pdir while idle)
        await h.play([H.hold_cores(0x0)])
        await h.write(H.REG_TX0 + 0, 0x3C)                 # response for frame 1; frame 2 gets the next one
        await h.write(H.REG_CTRL, 0x01)
        await ClockCycles(dut.clk, 20)
        r1 = await m.xfer(0xA5)
        await h.write(H.REG_TX0 + 0, 0xC3)                 # queue frame 3's response while idle
        r2 = await m.xfer(0x0F)                            # frame 2: nothing queued then -> DEFAULT 0xFF
        r3 = await m.xfer(0x81)
        got = await collect(h, 0, 3)
        dut._log.info(f"mode {mode}: master got {r1:#x} {r2:#x} {r3:#x}, target got {[hex(v) for v in got]}")
        assert got == [0xA5, 0x0F, 0x81], (mode, got)
        assert r1 == 0x3C, (mode, hex(r1))
        assert r2 == 0xFF, (mode, hex(r2))
        assert r3 == 0xC3, (mode, hex(r3))


# ---------------------------------------------------------------- timing precision (rubric A7-A9)

class EdgeLog:
    """Samples uo_out and uio_out every clock; records the clock number of each change per bit."""

    def __init__(self, dut):
        self.dut, self.cyc, self.edges = dut, 0, {}
        self.task = cocotb.start_soon(self.run())

    async def run(self):
        prev = None
        while True:
            await RisingEdge(self.dut.clk)
            self.cyc += 1
            cur = int(self.dut.uo_out.value)
            if prev is not None:
                for b in range(8):
                    if (cur ^ prev) >> b & 1:
                        self.edges.setdefault(b, []).append((self.cyc, (cur >> b) & 1))
            prev = cur

    def intervals(self, bit):
        """-> ([clocks high], [clocks low]) between consecutive edges on uo_out[bit]."""
        e = self.edges.get(bit, [])
        hi, lo = [], []
        for (c0, v0), (c1, _) in zip(e, e[1:]):
            (hi if v0 else lo).append(c1 - c0)
        return hi, lo


def blink_words(hi, lo):
    return prog_defs("blink.asm", {"HIDLY": hi - 1, "LODLY": lo - 2})


async def load_blink(h, core, pad, hi, lo):
    await h.play(H.load_core(core, blink_words(hi, lo), H.cfg_word(set_base=0, set_cnt=1)))
    await h.play([H.pinmap(pad, core, 0)])


@cocotb.test()
async def test_timing_exact_period(dut):
    """A7: output edges are exactly HI/LO clocks apart, and changing only a constant changes only that.
    Limits: one `delay` is at most 1023 clocks (so HI up to 1024 here), and `delay 0` costs 1 clock (so LO >= 3)."""
    for hi, lo in [(1000, 1000), (900, 101), (1024, 3), (2, 3), (37, 211)]:
        h = await start(dut)
        await h.play([H.hold_cores(0xF)])
        await load_blink(h, 0, 4, hi, lo)
        await h.play([H.hold_cores(0x0)])
        log = EdgeLog(dut)
        await h.write(H.REG_CTRL, 0x01)
        await ClockCycles(dut.clk, 6 * (hi + lo) + 100)
        his, los = log.intervals(4)
        dut._log.info(f"blink {hi}/{lo}: high {sorted(set(his))} low {sorted(set(los))} ({len(his)} periods)")
        assert len(his) >= 4 and len(los) >= 4, (hi, lo, his, los)
        assert set(his) == {hi}, (hi, lo, his)
        assert set(los) == {lo}, (hi, lo, los)
        log.task.cancel()


@cocotb.test()
async def test_timing_under_load(dut):
    """A7: the same exact intervals while other cores run UART/SPI and the host hammers the register port."""
    h = await start(dut)
    await h.play([H.hold_cores(0xF)])
    await load_blink(h, 0, 4, 200, 200)
    await h.play(H.load_core(1, prog("uart_tx.asm"), H.cfg_word(set_base=0, set_cnt=1, out_base=0)))
    await h.play(H.load_core(2, prog("spi_master.asm"),
                             H.cfg_word(set_base=0, set_cnt=2, out_base=2, out_cnt=1, out_shl=1, in_shl=1,
                                        autopush=1, in_base=4)))
    await h.play([H.pinmap(5, 1, 0), H.pinmap(1, 2, 0), H.pinmap(2, 2, 1), H.pinmap(3, 2, 2)])
    await h.play([H.hold_cores(0x0)])
    log = EdgeLog(dut)
    for b in (0xA5, 0x5A, 0xFF, 0x00):
        await h.write(H.REG_TX0 + 1, b)
        await h.write(H.REG_TX0 + 2, b)
    await h.write(H.REG_CTRL, 0x07)
    t0 = log.cyc
    while log.cyc - t0 < 12000:               # host traffic on every register path while the cores run
        await h.read(H.REG_ST0 + 0)
        await h.read(H.REG_RX0 + 2)
        await h.write(H.REG_IRQ, 0x05)
    his, los = log.intervals(4)
    dut._log.info(f"under load: high {sorted(set(his))} low {sorted(set(los))} ({len(his)} periods); "
                  f"uart edges {len(log.edges.get(5, []))}, spi sck edges {len(log.edges.get(1, []))}")
    assert len(log.edges.get(5, [])) > 4 and len(log.edges.get(1, [])) > 4, "neighbour cores did not run"
    assert len(his) >= 10 and set(his) == {200} and set(los) == {200}, (his, los)


@cocotb.test()
async def test_timing_core_skew(dut):
    """A9: two cores started by one CTRL write, same program, have zero edge skew and zero drift."""
    h = await start(dut)
    await h.play([H.hold_cores(0xF)])
    await load_blink(h, 0, 4, 300, 300)
    await load_blink(h, 1, 6, 300, 300)
    await h.play([H.hold_cores(0x0)])
    log = EdgeLog(dut)
    await h.write(H.REG_CTRL, 0x03)
    await ClockCycles(dut.clk, 4000)
    a, b = log.edges[4], log.edges[6]
    n = min(len(a), len(b))
    skews = [b[i][0] - a[i][0] for i in range(n)]
    dut._log.info(f"core0 vs core1 edge skew over {n} edges: {sorted(set(skews))}")
    assert n >= 10 and set(skews) == {0}, skews


@cocotb.test()
async def test_timing_input_latency(dut):
    """A8: clocks from a pad change to the program's visible reaction. Must be constant, and is logged for the ISA doc."""
    src = """
top:
    wait 1 pin 5
    set pins, 1
    wait 0 pin 5
    set pins, 0
    jmp top
"""
    h = await start(dut)
    await h.play([H.hold_cores(0xF)])
    await h.play(H.load_core(0, assemble(src), H.cfg_word(set_base=0, set_cnt=1)))
    await h.play([H.pinmap(4, 0, 0)])
    await h.play([H.hold_cores(0x0)])
    await h.write(H.REG_CTRL, 0x01)
    await ClockCycles(dut.clk, 20)

    lat = {1: set(), 0: set()}
    for gap in range(8):                             # vary the phase against the core's loop
        for level in (1, 0):                         # alternate so every drive is a real edge
            await ClockCycles(dut.clk, 7 + gap)
            h.extra = (h.extra & ~0x20) | (level << 5)
            dut.ui_in.value = h.ui | h.extra
            for n in range(1, 40):
                await RisingEdge(dut.clk)
                if (int(dut.uo_out.value) >> 4) & 1 == level:
                    lat[level].add(n)
                    break
            else:
                raise AssertionError(f"core never reacted to level {level}")
    dut._log.info(f"input-to-output latency (clocks, observed at the clock edge after the input is driven): "
                  f"rising {sorted(lat[1])}, falling {sorted(lat[0])}")
    assert len(lat[1]) == 1 and len(lat[0]) == 1, lat
    assert lat[1] == lat[0], lat
