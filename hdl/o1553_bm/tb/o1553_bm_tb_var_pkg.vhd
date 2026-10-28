---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Shared variables of the o1553_bm testbench: the memory model and the event log. In their own
-- package so that QuestaSim sees the bodies of the protected types before the shared variables.
--
-- Documentation: hdl/o1553_bm/docs/verification_plan.md

---------------------------------------------------------------------------------------------------
-- Libraries
---------------------------------------------------------------------------------------------------
library work;
    use work.o1553_bm_tb_pkg.all;

---------------------------------------------------------------------------------------------------
-- Package Header
---------------------------------------------------------------------------------------------------
package o1553_bm_tb_var_pkg is

    shared variable TbMem_v : TbMem_t;
    shared variable TbEv_v  : TbBmEv_t;

end package;
