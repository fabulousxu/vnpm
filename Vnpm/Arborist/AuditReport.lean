import Vnpm.Arborist.Command
import Vnpm.Audit.Analysis
import Vnpm.Install.QuickAudit

namespace Vnpm.Arborist.AuditReport

open Audit

def globalFailure : Graph.Error :=
  ⟨"EAUDITGLOBAL","`npm audit` does not support testing globals"⟩

def checkGlobal (globalMode : Bool) : Option Graph.Error :=
  if globalMode then some globalFailure else none

def location (s : String) := if s.isEmpty then "#ROOT" else s

def issue (a : Advisory) :=
  let title := (a.header.get? "title").map Inspect.asString |>.getD "undefined"
  let url := a.header.get "url"
  Config.redact (title ++ if Package.Update.truthy url then " " ++ Inspect.asString url else "")

def node (n : Graph.Node) := n.name ++ " " ++ location n.location

/-- Analysis prepends hits. The independent Arborist API displays its Sets
    in traversal order, before the sorting used in npm audit JSON. -/
def fields (e : Evidence) : Json.Fields :=
  [("name",.str e.name), ("issues",.arr (e.reasons.map (Json.str ∘ issue))),
   ("range",.str (Ranges.simplify e.versions e.range)),
   ("nodes",.arr (e.nodes.reverse.map (Json.str ∘ node)))] ++
  if e.tops.isEmpty then [] else [("topNodes",.arr (e.tops.reverse.map (Json.str ∘ location)))]

def top (items : List Evidence) := items.filter (!·.tops.isEmpty)

inductive Line where
  | heading
  | entry (e : Evidence)

def lines (items : List Evidence) : List Line :=
  let direct := top items
  items.map Line.entry ++ if direct.isEmpty then [] else .heading :: direct.map Line.entry

def render (color : Bool) : Line → String
  | .heading => "# top-level vulnerabilities"
  | .entry e => Inspect.value (some (.obj (fields e))) color 10

def scope (t : Graph.Tree) (workspaces : List String) (cfg : Config.Layers) :=
  Bulk.scope t (Install.QuickAudit.selected t workspaces) cfg

structure Invalid where
  message : String
  started : Option String := none

def scalar : Json → Option String
  | .str _ => some "string"
  | .num _ => some "number"
  | .bool _ => some "boolean"
  | _ => none

/-- JavaScript iterates strings by code point. Construction fails on
    the first scalar because Advisory sets the missing name property. -/
def entries (body : Json) : Except Invalid Json.Fields := do
  let mut out := #[]
  for (name,items) in Package.Update.entries body do
    let values ← match items with
      | .arr xs => pure xs
      | .str s => pure (s.toList.head?.toList.map (Json.str ∘ String.singleton))
      | _ => throw {message := "advisories is not iterable"}
    for source in values do
      if source == .null then throw {message := "Cannot read properties of null (reading 'id')"}
      if let some kind := scalar source then
        let message := "Cannot create property 'name' on " ++ kind ++ " '" ++ Inspect.asString source ++ "'"
        throw {message, started := some name}
      out := out.push (name,source)
  return out.toList

def done (ns : Nat) := "done in " ++ duration ns true

end Vnpm.Arborist.AuditReport
