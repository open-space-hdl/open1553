---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Shared objects of the o1553_bc testbench: the memory model and the log of the BC outputs. In their own
-- package so that QuestaSim sees the protected type bodies before the shared variables (vcom-1257).
--
-- Documentation: hdl/o1553_bc/docs/verification_plan.md

---------------------------------------------------------------------------------------------------
-- Libraries
---------------------------------------------------------------------------------------------------
library work;
    use work.o1553_bc_tb_pkg.all;

---------------------------------------------------------------------------------------------------
-- Package Header
---------------------------------------------------------------------------------------------------
package o1553_bc_tb_var_pkg is

    shared variable TbMem_v : TbMem_t;
    shared variable TbEv_v  : TbBcEv_t;

end package;
