# cocotb failing assertion fixture

`run.log` and `results.xml` reproduce one failed cocotb test: a 4-bit counter
`q` with synchronous reset, a test that holds reset for two clock edges, waits
three, then asserts `int(dut.q.value) == 99, f"q is {int(dut.q.value)}, expected 99"`.

## Provenance

Hand-written, not a captured run. The shape follows cocotb 2.1 with Icarus
Verilog 13: the log is a cocotb record whose continuation lines are indented
to the message column (so the traceback header, its frame lines and the final
exception line share that column), and `results.xml` is the cocotb 2.1
xUnit file (`<failure message=... type=...>` and a `sim_time_duration`
property in `ns`, the shapes `cocotb_junit.dart` documents).

The line positions are the ones the issue reports: the `Traceback (most recent
call last):` header is line 17 and `AssertionError: q is 2, expected 99` is
line 20. The log level of the `counts failed` record is written so that the
generic failure-line search reaches the traceback header first, as the report
describes. The driver's message comes from `results.xml`, so it does not
depend on that level.

Used by `test/services/simulator/cocotb_failure_message_test.dart`.
