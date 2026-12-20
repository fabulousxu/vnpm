import Vnpm.Graph.Funding
import Vnpm.CLI.Branch

namespace Vnpm.CLI.Funding

open Graph Graph.Funding

structure Row where
  name : String
  url : Option String
  children : List Row

abbrev Groups := Map (List String)

def group (key : String) (data : Json) (seen : Groups) :
    Nat → Except Graph.Error (Option Row × Groups)
  | 0 => .error ⟨"", "funding display limit exceeded"⟩
  | fuel + 1 => do
    let version := data.text "version"
    let name := key ++ (if version.isEmpty then "" else "@" ++ version)
    let url := (sources (data.get "funding")).head?.map (·.text "url")
    let prior := url.any seen.contains
    let mut next := seen
    if let some link := url then
      next := next.alter link fun prior => some (name :: prior.getD [])
    let mut rows := []
    for (dep, info) in (data.get "dependencies").fields do
      let (row, groups) ← group dep info next fuel
      next := groups
      if let some item := row then rows := item :: rows
    return (if prior then none else some ⟨name, url, rows.reverse⟩, next)

def Row.branch (row : Row) (groups : Groups) (unicode color : Bool) : Branch :=
  let label := match row.url with
    | none => row.name
    | some url =>
      let children := groups[url]?.getD [] |>.reverse
      let names := String.intercalate (paint color "2" "22" "," ++ " ") children
      let b : Branch := {label := paint color "34" "39" url, children := [{label := names}]}
      (b.render unicode).trimAscii.toString
  { label, children := row.children.attach.map fun child => child.val.branch groups unicode color }
termination_by sizeOf row
decreasing_by
  have h := List.sizeOf_lt_of_mem child.property
  cases row
  simp_all only [Row.mk.sizeOf_spec]
  omega

def human (data : Json) (unicode color : Bool) (fuel : Nat) : Except Graph.Error String := do
  let (some row, groups) ← group (data.text "name") data {} fuel |
    throw ⟨"", "missing funding root"⟩
  return (row.branch groups unicode color).render unicode

end Vnpm.CLI.Funding
