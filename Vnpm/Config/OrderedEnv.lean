import Vnpm.Data.StringKeys
import Std.Data.HashMap

namespace Vnpm.Config.Environment

/-- Object spread into a process environment. Each key keeps its first
    position, even across overwrites. Inherited association lists use
    first-match lookup. Assignments then apply from left to right. -/
def ordered (base updates : List (String × α)) : List (String × α) :=
  let table := Std.HashMap.ofList (base.reverse ++ updates)
  let keys := StringKeys.distinct ((base ++ updates).map Prod.fst)
  keys.filterMap fun key => table[key]?.map fun value => (key,value)

end Vnpm.Config.Environment
