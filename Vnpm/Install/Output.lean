import Vnpm.Install.Diff
import Vnpm.Graph.Funding
import Vnpm.CLI.Diagnostics

namespace Vnpm.Install.Output

open Graph Config CLI Diff

structure Summary where
  add : Array Json := #[]
  remove : Array Json := #[]
  change : Array Json := #[]
  funding : Nat := 0
  audited : Nat := 0
  deriving Repr

def entry (n : Node) : Json :=
  Json.object ([("name", .str n.name)] ++ (n.pkg.get? "version").toList.map ("version", ·) ++ [("path", .str n.path)])

def count (s : Summary) (e : Edit) (installed : Bool) : Summary :=
  match e with
  | .add n =>
    if installed || (n.inStore && !n.isLink) then {s with add := s.add.push (entry n)}
    else s
  | .remove n => {s with remove := s.remove.push (entry n)}
  | .change a b => {s with change := s.change.push (.obj [("from", entry a), ("to", entry b)])}

def Summary.json (s : Summary) : Json :=
  .obj [("add", .arr s.add.toList), ("added", .num s.add.size), ("audited", .num s.audited),
    ("change", .arr s.change.toList), ("changed", .num s.change.size), ("funding", .num s.funding),
    ("remove", .arr s.remove.toList), ("removed", .num s.remove.size)]

def summarize (plan : Plan) (tree : Tree) (fund : Bool) : Except Graph.Error Summary := do
  let mut s : Summary := {}
  for c in plan.visits do
    s := count s c.edit (tree.nodes.contains c.edit.node.location)
  if !fund then return s
  let info ← Funding.readTree tree
  return {s with funding := (info.get "length").render.toNat?.getD 0}

def duration (ms : Nat) : String :=
  let rounded := fun amount => toString ((ms + amount / 2) / amount)
  if ms ≥ 86400000 then rounded 86400000 ++ "d"
  else if ms ≥ 3600000 then rounded 3600000 ++ "h"
  else if ms ≥ 60000 then rounded 60000 ++ "m"
  else if ms ≥ 1000 then rounded 1000 ++ "s"
  else toString ms ++ "ms"

def quantity (n : Nat) := toString n ++ if n == 1 then " package" else " packages"

def Summary.message (s : Summary) (ms : Nat) : String := Id.run do
  let pieces := [("added", s.add.size), ("removed", s.remove.size), ("changed", s.change.size)].filterMap
    (fun (verb, n) => if n > 0 then some (verb ++ " " ++ quantity n) else none)
  let text := if pieces.isEmpty then "up to date"
    else if s.audited > 0 || pieces.length == 1 then String.intercalate ", " pieces
    else String.intercalate ", " pieces.dropLast ++ ", and " ++ pieces.getLast?.getD ""
  let audit := if s.audited == 0 then "" else
    (if pieces.isEmpty then ", " else ", and ") ++ "audited " ++ quantity s.audited
  return "\n" ++ text ++ audit ++ " in " ++ duration ms ++ "\n"

def funding (s : Summary) (global : Bool) : String :=
  if global || s.funding == 0 then ""
  else "\n" ++ quantity s.funding ++ (if s.funding == 1 then " is" else " are") ++
    " looking for funding\n  run `npm fund` for details\n"

def line (color : Bool) (c : Change) : String :=
  let n := c.edit.node
  let text := n.name ++ " " ++ n.pkg.text "version" "undefined"
  let label := fun tone verb => paint color tone "39" verb ++ " " ++ text
  match c.edit with
  | .add _ => label "32" "add" ++ "\n"
  | .remove _ => label "34" "remove" ++ "\n"
  | .change _ b => label "36" "change" ++ " => " ++ b.pkg.text "version" "undefined" ++ "\n"

def display (cfg : Layers) (plan : Plan) (s : Summary) (ms : Nat) (dry : Bool) : String := Id.run do
  if cfg.string "loglevel" == "silent" then return ""
  if cfg.flag "json" then return s.json.render "  " ++ "\n"
  let lines := if dry || cfg.flag "long" then
      String.join (plan.visits.map (line (cfg.string "color" == "always")))
    else ""
  return lines ++ s.message ms ++ funding s cfg.isGlobal

end Vnpm.Install.Output
