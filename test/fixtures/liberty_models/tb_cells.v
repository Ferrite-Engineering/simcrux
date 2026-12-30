// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0
//
// Runs every sequence of README.md against the models generated from
// cells.lib. Each expected value is the README's, derived by hand from the
// Liberty strings; nothing here was taken from the generator's output.
// Prints one FAIL line per wrong value, then PASS or FAILED <n>. Compiled
// with and without USE_POWER_PINS.
`timescale 1ns / 1ps
module tb;
  integer fails = 0;

  task check(input [8*32-1:0] what, input got, input want);
    begin
      if (got !== want) begin
        $display("FAIL %0s: got %b, want %b", what, got, want);
        fails = fails + 1;
      end
    end
  endtask

`ifdef USE_POWER_PINS
  // Supply ports are inouts: driven through nets.
  reg vpwr_r = 1'b1;
  reg vgnd_r = 1'b0;
  wire vpwr = vpwr_r;
  wire vgnd = vgnd_r;
`define PG , .VPWR(vpwr), .VGND(vgnd)
`else
`define PG
`endif

  // Combinational cells.
  reg a, b, en;
  wire y_inv, y_nand, y_xor, y_tbuf, y_iso;
  INV u_inv (.A(a), .Y(y_inv) `PG);
  NAND2 u_nand (.A(a), .B(b), .Y(y_nand) `PG);
  XOR2 u_xor (.A(a), .B(b), .Y(y_xor) `PG);
  TBUF u_tbuf (.A(a), .EN(en), .Y(y_tbuf) `PG);
  ISO u_iso (.A(a), .Y(y_iso) `PG);
  ANTENNA u_ant (.A(a) `PG);
  DECAP u_decap (`ifdef USE_POWER_PINS .VPWR(vpwr), .VGND(vgnd) `endif);

  // DFF, DFFN, DFFRS.
  reg clk, d, clkn, dn, rs_clk, rs_d, rn, sn;
  wire q_dff, q_dffn, q_rs, qn_rs;
  DFF u_dff (.CLK(clk), .D(d), .Q(q_dff) `PG);
  DFFN u_dffn (.CLK(clkn), .D(dn), .Q(q_dffn) `PG);
  DFFRS u_dffrs (.CLK(rs_clk), .D(rs_d), .RN(rn), .SN(sn), .Q(q_rs),
                 .QN(qn_rs) `PG);

  // A second DFFRS whose clear is held from time zero, clock idle.
  reg rn0, sn0, clk0, d0;
  wire q_rs0, qn_rs0;
  DFFRS u_dffrs0 (.CLK(clk0), .D(d0), .RN(rn0), .SN(sn0), .Q(q_rs0),
                  .QN(qn_rs0) `PG);
  initial begin
    rn0 = 0; sn0 = 1; clk0 = 0; d0 = 1;
  end

  // LATCH and ICG.
  reg g, ld, ck, gate;
  wire q_latch, gclk;
  LATCH u_latch (.D(ld), .G(g), .Q(q_latch) `PG);
  ICG u_icg (.CLK(ck), .GATE(gate), .GCLK(gclk) `PG);

  integer i;

  initial begin
    // DFFRS step 0: a clear held from time zero clears at once.
    #1;
    check("DFFRS 0 held clear Q", q_rs0, 1'b0);
    check("DFFRS 0 held clear QN", qn_rs0, 1'b1);
    // INV, NAND2 (space-AND), XOR2: every input combination.
    for (i = 0; i < 4; i = i + 1) begin
      {a, b} = i[1:0];
      #1;
      check("INV", y_inv, ~a);
      check("NAND2", y_nand, ~(a & b));
      check("XOR2", y_xor, a ^ b);
    end
    // TBUF: high impedance while EN is 0.
    en = 0; a = 0; #1; check("TBUF en0 a0", y_tbuf, 1'bz);
    a = 1; #1; check("TBUF en0 a1", y_tbuf, 1'bz);
    en = 1; a = 0; #1; check("TBUF en1 a0", y_tbuf, 1'b0);
    a = 1; #1; check("TBUF en1 a1", y_tbuf, 1'b1);
    // ISO: A, and x while the supply is down (under the define).
    a = 0; #1; check("ISO a0", y_iso, 1'b0);
    a = 1; #1; check("ISO a1", y_iso, 1'b1);
`ifdef USE_POWER_PINS
    vpwr_r = 0; #1; check("ISO vpwr0", y_iso, 1'bx);
    vpwr_r = 1; vgnd_r = 1; #1; check("ISO vgnd1", y_iso, 1'bx);
    vgnd_r = 0; #1; check("ISO restored", y_iso, 1'b1);
    vpwr_r = 1'bz; #1; check("ISO vpwr floating", y_iso, 1'bx);
    vpwr_r = 1; #1; check("ISO tied again", y_iso, 1'b1);
`endif

    // DFF: capture on the rising edge only.
    clk = 0; d = 1; #1; clk = 1; #1; check("DFF 1", q_dff, 1'b1);
    d = 0; #1; check("DFF 2 high", q_dff, 1'b1);
    clk = 0; #1; check("DFF 3 fall", q_dff, 1'b1);
    clk = 1; #1; check("DFF 4 rise", q_dff, 1'b0);
    d = 1; clk = 0; #1; check("DFF 5 fall", q_dff, 1'b0);
    // DFF: a clock through x (README "x and z").
    clk = 1'bx; #1; check("DFF 6 0-x Q!=D", q_dff, 1'bx);
    clk = 1; #1; check("DFF 7 x-1 Q!=D", q_dff, 1'bx);
    clk = 0; #1; clk = 1; #1; check("DFF 8 clean edge", q_dff, 1'b1);
    clk = 0; #1; clk = 1'bx; #1; check("DFF 9 0-x Q==D", q_dff, 1'b1);
    clk = 1; #1; check("DFF 9 x-1 Q==D", q_dff, 1'b1);
    d = 0; #1; clk = 1'bx; #1; check("DFF 10 1-x", q_dff, 1'b1);
    clk = 0; #1; check("DFF 10 x-0", q_dff, 1'b1);

    // DFFN: capture on the falling edge only.
    clkn = 1; dn = 1; #1; clkn = 0; #1; check("DFFN 1", q_dffn, 1'b1);
    dn = 0; clkn = 1; #1; check("DFFN 2 rise", q_dffn, 1'b1);
    clkn = 0; #1; check("DFFN 3 fall", q_dffn, 1'b0);

    // DFFRS: clear and preset by level, release order included.
    rs_clk = 0; rn = 1; sn = 1; rs_d = 1; #1;
    rs_clk = 1; #1; rs_clk = 0; #1;
    check("DFFRS 1 Q", q_rs, 1'b1); check("DFFRS 1 QN", qn_rs, 1'b0);
    rn = 0; #1; check("DFFRS 2 clr Q", q_rs, 1'b0);
    check("DFFRS 2 clr QN", qn_rs, 1'b1);
    rn = 1; #1; check("DFFRS 2 rel Q", q_rs, 1'b0);
    check("DFFRS 2 rel QN", qn_rs, 1'b1);
    sn = 0; #1; check("DFFRS 3 pre Q", q_rs, 1'b1);
    check("DFFRS 3 pre QN", qn_rs, 1'b0);
    sn = 1; #1; check("DFFRS 3 rel Q", q_rs, 1'b1);
    check("DFFRS 3 rel QN", qn_rs, 1'b0);
    rn = 0; sn = 0; #1; check("DFFRS 4 both Q", q_rs, 1'b0);
    check("DFFRS 4 both QN", qn_rs, 1'b1);
    rn = 1; #1; check("DFFRS 5 clr rel Q", q_rs, 1'b1);
    check("DFFRS 5 clr rel QN", qn_rs, 1'b0);
    sn = 1; #1; check("DFFRS 6 pre rel Q", q_rs, 1'b1);
    check("DFFRS 6 pre rel QN", qn_rs, 1'b0);
    rn = 0; sn = 0; #1; check("DFFRS 7 both Q", q_rs, 1'b0);
    check("DFFRS 7 both QN", qn_rs, 1'b1);
    sn = 1; #1; check("DFFRS 8 pre rel Q", q_rs, 1'b0);
    check("DFFRS 8 pre rel QN", qn_rs, 1'b1);
    rn = 1; #1; check("DFFRS 9 clr rel Q", q_rs, 1'b0);
    check("DFFRS 9 clr rel QN", qn_rs, 1'b1);
    rs_d = 1; rs_clk = 1; #1; check("DFFRS 10 capture", q_rs, 1'b1);
    rn = 0; #1; check("DFFRS 10 clear", q_rs, 1'b0);
    rn = 1; #1; check("DFFRS 10 release high", q_rs, 1'b0);
    rs_clk = 0; #1; rs_clk = 1; #1; check("DFFRS 10 next edge", q_rs, 1'b1);
    // DFFRS: an asynchronous input at x or z (README "x and z").
    rs_clk = 0; #1;
    rn = 1'bx; #1; check("DFFRS 11 clear x Q", q_rs, 1'bx);
    check("DFFRS 11 clear x QN", qn_rs, 1'bx);
    rn = 1; #1; check("DFFRS 12 release Q", q_rs, 1'bx);
    check("DFFRS 12 release QN", qn_rs, 1'bx);
    rs_d = 0; #1; rs_clk = 1; #1; check("DFFRS 13 capture Q", q_rs, 1'b0);
    check("DFFRS 13 capture QN", qn_rs, 1'b1);
    rs_clk = 0; #1;
    sn = 1'bz; #1; check("DFFRS 14 preset z Q", q_rs, 1'bx);
    check("DFFRS 14 preset z QN", qn_rs, 1'bx);
    sn = 1; #1; check("DFFRS 14 release Q", q_rs, 1'bx);
    rs_d = 1; #1; rs_clk = 1; #1; check("DFFRS 15 capture Q", q_rs, 1'b1);
    check("DFFRS 15 capture QN", qn_rs, 1'b0);

    // LATCH: transparent while G is 1.
    g = 1; ld = 1; #1; check("LATCH 1 open d1", q_latch, 1'b1);
    ld = 0; #1; check("LATCH 1 open d0", q_latch, 1'b0);
    ld = 1; #1; check("LATCH 2 open d1", q_latch, 1'b1);
    g = 0; #1; check("LATCH 2 close", q_latch, 1'b1);
    ld = 0; #1; check("LATCH 2 closed d0", q_latch, 1'b1);
    g = 1; #1; check("LATCH 3 open", q_latch, 1'b0);
    // LATCH: an enable at x (README "x and z").
    g = 0; #1; ld = 1; #1; check("LATCH 4 closed", q_latch, 1'b0);
    g = 1'bx; #1; check("LATCH 4 enable x Q!=D", q_latch, 1'bx);
    g = 0; #1; check("LATCH 5 closed on x", q_latch, 1'bx);
    g = 1; #1; check("LATCH 5 open", q_latch, 1'b1);
    g = 0; #1; g = 1'bx; #1; check("LATCH 6 enable x Q==D", q_latch, 1'b1);

    // ICG: latch_posedge.
    ck = 0; gate = 0; #1; check("ICG 1 low", gclk, 1'b0);
    ck = 1; #1; check("ICG 1 gated", gclk, 1'b0);
    ck = 0; gate = 1; #1; check("ICG 2 low", gclk, 1'b0);
    ck = 1; #1; check("ICG 2 passes", gclk, 1'b1);
    gate = 0; #1; check("ICG 3 closed", gclk, 1'b1);
    ck = 0; #1; check("ICG 4 low", gclk, 1'b0);
    ck = 1; #1; check("ICG 4 gated", gclk, 1'b0);
    // ICG: an input no table row matches (README "x and z").
    ck = 0; #1; gate = 1'bx; #1; check("ICG 5 gate x low", gclk, 1'b0);
    ck = 1; #1; check("ICG 6 gate x high", gclk, 1'bx);
    ck = 0; #1; gate = 1; #1; check("ICG 7 low", gclk, 1'b0);
    ck = 1; #1; check("ICG 7 passes", gclk, 1'b1);

    if (fails == 0) $display("PASS");
    else $display("FAILED %0d", fails);
    $finish;
  end
endmodule
