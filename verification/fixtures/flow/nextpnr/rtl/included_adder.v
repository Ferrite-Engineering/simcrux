// path_adder.v with its width taken from a header in another directory and a
// define: the same 24-bit carry chain between the same registers, so it has
// path_adder's timing. Synthesis stops on the `include unless the entry's
// include_dirs reach Yosys, and on `ADDER_WIDTH unless its defines do.
`include "adder_width.vh"
module included_adder (
  input  wire clk,
  input  wire d,
  output wire q
);
  reg [`ADDER_MSB:0] src_a;
  reg [`ADDER_MSB:0] src_b;
  reg [`ADDER_MSB+1:0] sum_q;
  always @(posedge clk) begin
    src_a <= {src_a[`ADDER_MSB-1:0], d};
    src_b <= {src_b[`ADDER_MSB-1:0], d ^ src_b[`ADDER_MSB]};
    sum_q <= src_a + src_b;
  end
  assign q = ^sum_q;
endmodule
