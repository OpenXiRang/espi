package Espi;

import Vector::*;
import ConfigReg::*;
import RegIf::*;
import EspiRegs::*;

typedef struct {
  Bool lpc;
} EspiCfg;

interface EspiIfc#(numeric type aw, numeric type dw, numeric type fifoDepth);
  interface RegIf#(aw, dw) regs;
  (* always_ready *) method Bool irq;
endinterface

function Bit#(8) crc8AtmWord(Bit#(8) crc, Bit#(32) w);
  Bit#(8) c = crc;
  for (Integer b = 0; b < 4; b = b + 1) begin
    Bit#(8) x = w[(b * 8 + 7) : (b * 8)];
    c = c ^ x;
    for (Integer k = 0; k < 8; k = k + 1)
      c = (c[7] == 1'b1) ? ((c << 1) ^ 8'h07) : (c << 1);
  end
  return c;
endfunction

module mkEspi#(EspiCfg cfg)(EspiIfc#(aw, dw, fifoDepth))
    provisos (Mul#(TDiv#(dw, 8), 8, dw), Add#(_a, 8, aw), Add#(_w0, 32, dw));

  EspiRegsIfc#(aw, dw) r <- mkEspiRegs;

  Integer nDepth = valueOf(fifoDepth);
  Vector#(fifoDepth, Reg#(Bit#(32))) oobFifo <- replicateM(mkConfigReg(0));
  Reg#(Bit#(8))  oobCntR <- mkConfigReg(0);
  Reg#(Bit#(8))  crcR    <- mkConfigReg(0);
  Reg#(Bit#(32)) postR   <- mkConfigReg(0);
  Reg#(Bool)     alertR  <- mkConfigReg(False);

  Reg#(Bool)     oobP[2] <- mkCReg(2, False);
  Reg#(Bit#(32)) oobV[2] <- mkCReg(2, 0);
  Reg#(Bool)     lpcP[2] <- mkCReg(2, False);
  Reg#(Bit#(8))  lpcV[2] <- mkCReg(2, 0);
  Reg#(Bool)     clrP[2] <- mkCReg(2, False);

  Bit#(32) oobRd = 0;
  for (Integer i = 0; i < nDepth; i = i + 1)
    if (r.oob_idx == fromInteger(i)) oobRd = oobFifo[i];

  (* no_implicit_conditions, fire_when_enabled *)
  rule drive_regs;
    Bit#(16) nd16 = fromInteger(nDepth);
    r.arch_id_in(32'h0600_006A);
    r.cap_in({ 15'b0, pack(cfg.lpc), nd16 });
    r.version_in(32'h0001_0000);
    r.vw_in_in((r.ctrl[1] == 1'b1) ? r.vw_out : 0);
    r.oob_rx_in(oobRd);
    r.crc_val_in(zeroExtend(crcR));
    r.lpc_post_in(cfg.lpc ? postR : 0);
    r.sts_in({ 16'b0, oobCntR, 6'b0, (oobCntR != 0 ? 1'b1 : 1'b0), pack(alertR) });
  endrule

  rule step_espi;
    if (clrP[0]) begin
      clrP[0] <= False;
      alertR  <= False;
      oobCntR <= 0;
      crcR    <= 0;
    end else begin
      if (oobP[0]) begin
        oobP[0] <= False;
        if (oobCntR < fromInteger(nDepth)) begin
          for (Integer i = 0; i < nDepth; i = i + 1)
            if (oobCntR == fromInteger(i)) oobFifo[i] <= oobV[0];
          oobCntR <= oobCntR + 1;
        end
        crcR   <= crc8AtmWord(crcR, oobV[0]);
        alertR <= True;
      end else if (lpcP[0]) begin
        lpcP[0] <= False;
        if (cfg.lpc && (r.ctrl[4] == 1'b1) && (r.lpc_addr[15:0] == 16'h0080)) begin
          postR  <= zeroExtend(lpcV[0]);
          alertR <= True;
        end
      end
    end
  endrule

  interface RegIf regs;
    method ActionValue#(RegRsp#(dw)) access(RegReq#(aw, dw) req);
      Bit#(8) a = truncate(req.addr);
      if (req.write) begin
        Bit#(32) v = truncate(req.wdata);
        if (a == 8'h0C && r.ctrl[2] == 1'b1) begin
          oobP[1] <= True;
          oobV[1] <= v;
        end else if (a == 8'h24) begin
          lpcP[1] <= True;
          lpcV[1] <= v[7:0];
        end else if (a == 8'h30 && v[0] == 1'b1) begin
          clrP[1] <= True;
        end
      end
      let rsp <- r.regs.access(req);
      return rsp;
    endmethod
  endinterface

  method Bool irq = (r.irq_en != 0) && alertR;
endmodule

endpackage
