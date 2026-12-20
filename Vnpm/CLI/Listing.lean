import Vnpm.Graph.Listing
import Vnpm.CLI.Branch
import Vnpm.CLI.Diagnostics

namespace Vnpm.CLI.Listing

open Vnpm.Graph Graph.Listing Config

/-- Fold the breadth-first observations from the leaves up. An item excluded by
    the filter is retained precisely when a descendant was included. -/
def assemble {α : Type} (s : State) (f : Item → List (String × α) → α) : Option (α × Bool) := Id.run do
  let mut groups : Std.HashMap Nat (List (String × α)) := {}
  for (item, idx) in s.items.toList.zipIdx.reverse do
    let children := groups[idx]?.getD []
    let visible := item.included || !children.isEmpty
    let some parent := item.parent | return some (f item children, visible)
    if visible then
      let next := (item.name, f item children)
      groups := (groups.erase idx).alter parent fun xs => some (next :: xs.getD [])
  return none

def merge (left right : Json) : Json :=
  right.fields.foldl (fun result field => result.set field.1 field.2) left

def strings (texts : List String) := Json.arr (texts.map Json.str)

def jsonItem (long : Bool) (rootProblems : List String) (rootError : Bool)
    (item : Item) (children : Json.Fields) : Json := Id.run do
  let mut out := Json.obj []
  if let some n := item.node then
    if !n.version.isEmpty then out := out.set "version" (.str n.version)
    if !item.deduped && !n.resolved.isEmpty then out := out.set "resolved" (.str n.resolved)
    if let some flag := item.overridden then out := out.set "overridden" (.bool flag)
    if !item.deduped && !n.isLink then
      for key in ["packageExtensionsApplied", "npmExtensionApplied"] do
        if Package.Update.truthy (n.pkg.get key) then out := out.set key (n.pkg.get key)
    if n.isRoot && !n.pkg.fields.isEmpty then
      out := out.set "name" (.str (if n.packageName.isEmpty then n.name else n.packageName))
    if long then
      out := merge (out.set "name" (.str n.name)) (n.pkg.erase "dependencies")
      out := (out.set "extraneous" (.bool false)).set "path" (.str n.path)
      let deps := merge (n.pkg.get "dependencies" (.obj [])) (n.pkg.get "optionalDependencies")
      out := out.set "_dependencies" deps
      for key in ["devDependencies", "peerDependencies"] do
        let groupValue := n.pkg.get key
        out := out.set key (if Package.Update.truthy groupValue then groupValue else .obj [])
    if item.extraneous then out := out.set "extraneous" (.bool true)
    if !item.invalid.isEmpty then out := out.set "invalid" (.str item.invalid)
    if !item.deduped && !n.isLink && Package.Update.truthy (n.pkg.get "patched") then
      out := out.assign "patched" ((n.pkg.get "patched").get? "path")
  else if !item.optional then
    if let some spec := item.required then out := out.set "required" (.str spec)
    out := out.set "missing" (.bool true)
  let issues := if item.parent.isNone then rootProblems else if item.included then item.problems else []
  if !issues.isEmpty then out := out.set "problems" (strings issues)
  if item.parent.isNone && rootError then out := out.set "invalid" (.bool true)
  if !children.isEmpty then out := out.set "dependencies" (Json.object children)
  return Json.object out.fields

def parseable (s : State) (long : Bool) : String :=
  let rows := s.items.toList.filterMap fun item => do
    let n ← item.node
    guard (item.included && !item.deduped)
    if !long then return n.path
    let real := if n.path == n.realpath then "" else ":" ++ n.realpath
    let extra := if item.extraneous then ":EXTRANEOUS" else ""
    let invalid := if s.invalid.contains n.location then ":INVALID" else ""
    let override := if item.overridden == some true then ":OVERRIDDEN" else ""
    return n.path ++ ":" ++ item.pkgid ++ real ++ extra ++ invalid ++ override
  (String.intercalate "\n" rows).trimAscii.toString

def extensionText (value : Json) : String :=
  let groups := ["dependencies", "optionalDependencies", "peerDependencies", "peerDependenciesMeta"]
  String.intercalate ", " <| groups.flatMap fun field =>
    (value.get field).items.filterMap fun v => v.string?.map (field ++ "." ++ ·)

def humanLabel (tree : Tree) (long filter color : Bool) (item : Item) : String := Id.run do
  let mut text := item.pkgid
  let yellow := paint color "33" "39"
  let red := paint color "31" "39"
  let dim := paint color "2" "22"
  if let some n := item.node then
    if n.workspace && !item.deduped then text := paint color "94" "39" text
    if n.isRoot then
      if n.pkg.fields.isEmpty || tree.opts.global then text := n.path
      else text := text ++ (if long then "\n" else " ") ++ n.path
  if filter && item.included && item.parent.isSome then text := yellow text
  if item.missingBy.isSome then
    let msg := if item.optional then yellow "UNMET OPTIONAL DEPENDENCY" else red "UNMET DEPENDENCY"
    text := msg ++ " " ++ text
  if item.deduped then text := text ++ " " ++ dim "deduped"
  if !item.invalid.isEmpty then text := text ++ " " ++ red ("invalid: " ++ item.invalid)
  if item.extraneous then text := text ++ " " ++ red "extraneous"
  if item.overridden == some true then text := text ++ " " ++ dim "overridden"
  if let some n := item.node then
    if !item.deduped then
      if !n.isLink then
        if let some patch := ((n.pkg.get "patched").get "path").string? then
          text := text ++ " " ++ paint color "36" "39" ("[patched: " ++ patch ++ "]")
        for (key, title) in [("packageExtensionsApplied", "packageExtensions"), ("npmExtensionApplied", ".npm-extension")] do
          let ext := extensionText (n.pkg.get key)
          if !ext.isEmpty then text := text ++ " " ++ dim (title ++ ": " ++ ext)
      if !n.resolved.isEmpty then
        let spec := Package.Spec.parse ⟨tree.opts.root, tree.opts.home⟩ n.resolved
        if spec.toOption.any (·.type == "git") then text := text ++ " (" ++ n.resolved ++ ")"
    if n.isLink then text := text ++ " -> ./" ++ n.target
    if long then text := text ++ "\n" ++ n.pkg.text "description"
  return text

def human (tree : Tree) (long filter color : Bool) (item : Item)
    (children : List (String × Branch)) : Branch :=
  let label := humanLabel tree long filter color item
  let children := if children.isEmpty && item.parent.isNone then [{label := "(empty)"}]
    else children.map Prod.snd
  {label, children}

end Vnpm.CLI.Listing
