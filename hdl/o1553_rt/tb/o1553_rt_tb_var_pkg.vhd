---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Objects of the o1553_rt testbench shared by the harness and the test sequence: the memory model and
-- the log of the RT outputs. In a package of their own, after the body of their protected types
-- (QuestaSim does not accept a shared variable of a protected type before its body).
--
-- Documentation: hdl/o1553_rt/docs/verification_plan.md

---------------------------------------------------------------------------------------------------
-- Libraries
---------------------------------------------------------------------------------------------------
library work;
    use work.o1553_rt_tb_pkg.all;

---------------------------------------------------------------------------------------------------
-- Package Header
---------------------------------------------------------------------------------------------------
package o1553_rt_tb_var_pkg is

    shared variable TbMem_v : TbMem_t;
    shared variable TbEv_v  : TbRtEv_t;

end package;
