"""eSPI behavioral testbench: Virtual Wire loopback, OOB FIFO + CRC-8, optional LPC 80h POST, IRQ."""
import json
import pathlib
import sys

out = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else ".").resolve()
out.mkdir(parents=True, exist_ok=True)
cfg = json.loads(sys.argv[2]) if len(sys.argv) > 2 else {}
label = cfg.get("label", "")
k = cfg.get("knobs") or {}
fd = int(k.get("fifoDepth", 16))
lpc = bool(k.get("lpc", True))

(out / f"Espi{label}Tb.bsv").write_text(f'''package Espi{label}Tb;

import ConfigReg::*;
import RegIf::*;
import Espi::*;

(* synthesize *)
module mkEspi{label}Tb(Empty);
  EspiIfc#(8, 32, {fd}) dut <- mkEspi(EspiCfg {{ lpc: {str(lpc).title()} }});
  Reg#(Bit#(8)) step <- mkConfigReg(0);
  Reg#(Bool) bad <- mkReg(False);
  Reg#(Bool) irqObs <- mkConfigReg(False);

  rule obs_irq;
    irqObs <= dut.irq;
  endrule

  rule run;
    Bool failNow = False;
    case (step)
      0: noAction;
      1: begin
        let _ <- dut.regs.access(RegReq {{ addr: 8'h00, write: True, wdata: 32'h1F, wstrb: 4'hF }});
      end
      2: begin
        let _ <- dut.regs.access(RegReq {{ addr: 8'h0C, write: True, wdata: 32'hDEAD_BEEF, wstrb: 4'hF }});
      end
      4: begin
        if (irqObs) begin $display("FAIL irq_en=0 but irq asserted"); failNow = True; end
        let _ <- dut.regs.access(RegReq {{ addr: 8'h1C, write: True, wdata: 32'h1, wstrb: 4'hF }}); // irq_en=1
      end
      6: begin
        let oob <- dut.regs.access(RegReq {{ addr: 8'h10, write: False, wdata: 0, wstrb: 4'hF }});
        let crc <- dut.regs.access(RegReq {{ addr: 8'h18, write: False, wdata: 0, wstrb: 4'hF }});
        if (!irqObs || oob.rdata != 32'hDEAD_BEEF || crc.rdata == 0) begin
          $display("FAIL espi oob=%08h crc=%08h irq=%b", oob.rdata, crc.rdata, irqObs);
          failNow = True;
        end
      end
      7: begin
        let _ <- dut.regs.access(RegReq {{ addr: 8'h24, write: True, wdata: 32'hAA, wstrb: 4'hF }}); // POST 80h
      end
      9: begin
        let post <- dut.regs.access(RegReq {{ addr: 8'h28, write: False, wdata: 0, wstrb: 4'hF }});
        if ({str(lpc).title()} && post.rdata != 32'hAA) begin
          $display("FAIL post=%08h", post.rdata);
          failNow = True;
        end
      end
      default: if (step >= 11) begin
        if (bad || failNow) $finish(1);
        else begin $display("PASS EspiTb"); $finish(0); end
      end
    endcase
    if (failNow) bad <= True;
    step <= step + 1;
  endrule
endmodule

endpackage
''', encoding="utf-8")
