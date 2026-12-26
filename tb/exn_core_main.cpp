#include "Vexn_core_tb.h"
#include "verilated.h"
#if VM_TRACE
#include "verilated_vcd_c.h"
#include <cstring>
#include <string>
#endif
#include <cstdio>

int main(int argc, char **argv) {
  Verilated::commandArgs(argc, argv);
  Vexn_core_tb tb;

#if VM_TRACE
  Verilated::traceEverOn(true);
  VerilatedVcdC tfp;
  tb.trace(&tfp, 99);
  const char *vcd_path = Verilated::commandArgsPlusMatch("VCD=");
  std::string wave_file = "wave.vcd";
  if (vcd_path && vcd_path[0] != '\0') {
    const char *eq = std::strchr(vcd_path, '=');
    if (eq && eq[1] != '\0')
      wave_file = eq + 1;
  }
  tfp.open(wave_file.c_str());
  vluint64_t sim_time = 0;
#endif

  auto step = [&]() {
    tb.clk = 0;
    tb.eval();
#if VM_TRACE
    tfp.dump(sim_time++);
#endif
    tb.clk = 1;
    tb.eval();
#if VM_TRACE
    tfp.dump(sim_time++);
#endif
  };

  tb.clk = 0;
  tb.rst_n = 0;
  for (int i = 0; i < 4; ++i)
    step();
  tb.rst_n = 1;

  while (!tb.done && !Verilated::gotFinish())
    step();

#if VM_TRACE
  tfp.close();
#endif

  return (tb.done && tb.pass) ? 0 : 1;
}
