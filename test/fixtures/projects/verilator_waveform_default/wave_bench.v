// A testbench that records its own waveform with $dumpfile / $dumpvars and
// carries no workaround for the tool (no `ifdef block that turns tracing on
// by hand). It runs under the default waveform policy, so the build is
// traced and the generated main must enable tracing before time 0.
//
// The dump is named wave.vcd, as a simulator-neutral testbench would name
// it; the tool writes whichever format the build was traced for into it.
//
// MAKE_IT_FAIL turns the same bench into a failing test, whose work folder
// (and dump) the default policy keeps.
//
// NOTE: no comment in this file may begin with the tool's name: the tool
// parses such comments as metacomment pragmas and hard-errors on them.
module tb_wave;
  reg clk = 0;
  reg [3:0] count = 0;
  always #5 clk = ~clk;
  always @(posedge clk) count <= count + 1;
  initial begin
    $dumpfile("wave.vcd");
    $dumpvars(0, tb_wave);
    #100;
`ifdef MAKE_IT_FAIL
    $display("TEST FAILED: failing on purpose, count=%0d", count);
`else
    if (count != 10) $display("TEST FAILED: count=%0d", count);
    else $display("TEST PASSED");
`endif
    $finish;
  end
endmodule
