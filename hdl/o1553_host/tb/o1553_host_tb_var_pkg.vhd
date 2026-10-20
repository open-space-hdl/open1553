---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Shared variables of the o1553_host testbench, in their own package after the body of their
-- protected type (QuestaSim requires the body before a shared variable of the type).

---------------------------------------------------------------------------------------------------
-- Libraries
---------------------------------------------------------------------------------------------------
library work;
    use work.o1553_host_tb_pkg.all;

---------------------------------------------------------------------------------------------------
-- Package Header
---------------------------------------------------------------------------------------------------
package o1553_host_tb_var_pkg is

    -- Reference model of the buffer memory: the test sequence and the requester model apply their writes
    shared variable TbRef_v : TbRef_t;

end package;
