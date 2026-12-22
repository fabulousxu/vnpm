import Vnpm.Api.Protocol

namespace Vnpm.Api.ArbCaseMap

/-- A single table per JS realm. The caller scans UTF-16 units without
    any IPC while walking the graph. An absent unit delegates the entire
    key to the host's NFKD and Unicode lowercase operations. -/
def simple (unit : Nat) : Bool := unit < 65 || 90 < unit

def units : List Nat := (List.range 128).filter simple

def table : List Json := units.map fun (i : Nat) => .num i

def plan : Json → Result
  | .null => .ok (.arr [.str "NFKD",.arr table])
  | _ => .error invalid

end Vnpm.Api.ArbCaseMap
