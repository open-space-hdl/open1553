---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Shared variables of the o1553_core testbench, in their own package after the body of their
-- protected type (QuestaSim requires the body before a shared variable of the type).

---------------------------------------------------------------------------------------------------
-- Libraries
---------------------------------------------------------------------------------------------------
library work;
    use work.o1553_core_tb_pkg.all;

---------------------------------------------------------------------------------------------------
-- Package Header
---------------------------------------------------------------------------------------------------
package o1553_core_tb_var_pkg is

    -- Word counts of the valid messages of the bus controller process
    shared variable TbMsgLog_v : TbMsgLog_t;

end package;
