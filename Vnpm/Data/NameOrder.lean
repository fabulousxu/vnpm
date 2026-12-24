import Vnpm.Archive.PackageOrder
import Vnpm.Data.Collate

namespace Vnpm.NameOrder

open Archive.PackageOrder (Rank needed indices? decode reorder)

abbrev Table := Std.HashMap String Rank

/-- One ICU query may cover several lists. Repeated spellings use the
    same rank, while equivalent spellings retain their input order. -/
def table? (names : List String) (reply : Json) : Option Table := do
  let .arr rows := reply | none
  guard (rows.length == names.length)
  let ranks ← rows.mapM fun row => (indices? row).bind (decode .workspace names.length)
  return Std.HashMap.ofList (names.zip ranks)

def printable (names : List String) : Bool :=
  !names.any (needed .workspace)

/-- Reject an absent or incomplete set of ranks for a non-ASCII list.
    Only printable ASCII has a local collation table. -/
def sortBy? {α : Type} (table : Option Table) (items : List α) (name : α → String) :
    Option (List α) := do
  match table with
  | none =>
    guard (printable (items.map name))
    return Collate.sortBy items name
  | some ranks =>
    let keys ← items.mapM fun item => ranks[name item]?
    reorder items keys

end Vnpm.NameOrder
