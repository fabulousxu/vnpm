import Std.Data.HashSet

namespace Vnpm.StringKeys

/-- The hash table is only a membership index. The list preserves
    the exact spelling and insertion order of the first occurrence. -/
def scan (seen : Std.HashSet String) (rev : List String) : List String → List String
  | [] => rev.reverse
  | k :: ks =>
    let (known,next) := seen.containsThenInsert k
    scan next (if known then rev else k :: rev) ks

def distinct (names : List String) := scan {} [] names

end Vnpm.StringKeys
