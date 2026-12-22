import Vnpm.Lifecycle.AllowScripts
import Vnpm.Data.Inspect

namespace Vnpm.Lifecycle.Review

open Graph ScriptIdentity Package.Update

structure Options where
  entries : Json.Fields := []
  ignore : Bool := false
  includeIgnored : Bool := false
  bypass : Bool := false
  skipExtraneous : Bool := false
  inert : Locations := {}

def enabled (o : Options) : Bool := !o.bypass && (!o.ignore || o.includeIgnored)

def included (root workspace link bundled inert disconnected : Bool) : Bool :=
  !root && !workspace && !link && !bundled && !inert && !disconnected

def candidate (o : Options) (t : Tree) (n : Node) (s : Subject) : Bool :=
  included n.isRoot n.workspace n.isLink s.bundled (o.inert.contains n.location)
    (o.skipExtraneous && (t.flagsAt n.location).extraneous && n.parent.isNone && s.links.isEmpty)

def pending (o : Options) (t : Tree) (n : Node) (s : Subject) : Bool :=
  enabled o && candidate o t n s && (AllowScripts.verdict s o.entries).isNone

/-- Enumerate only relevant events. prepare uses the graph's direct
    registry flag. Store-link fallback is for policy matching only. -/
def explicit (pkg : Json) (registry : Bool) : Json.Fields :=
  (["preinstall","install","postinstall"] ++ if registry then [] else ["prepare"]).filterMap fun k => do
    let body ← (pkg.get "scripts").get? k
    guard (truthy body)
    return (k,body)

def considerGyp (pkg : Json) : Bool :=
  let scripts := pkg.get "scripts"
  !truthy (scripts.get "preinstall") && !truthy (scripts.get "install") &&
    !(pkg.get "gypfile" matches .bool false)

/-- Missing and unreadable disk manifests are distinct. Arborist suppresses
    binding.gyp on a missing or differently versioned package. -/
inductive Disk where
  | missing
  | unreadable
  | manifest (pkg : Json)
  deriving Repr

def sameVersion (pkg : Json) (disk : Disk) : Bool :=
  !truthy (pkg.get "version") || match disk with
  | .missing => false
  | .unreadable => true
  | .manifest data => data.get "version" == pkg.get "version"

def placeholder := "(install scripts present)"

/-- Advisory only. A lockfile presence marker must never become a command. -/
def enumerate (pkg : Json) (registry gyp : Bool) (disk : Disk) : Json.Fields := Id.run do
  let scripts := explicit pkg registry
  if gyp && considerGyp pkg && sameVersion pkg disk then
    return scripts ++ [("install",.str "node-gyp rebuild")]
  if !scripts.isEmpty || !Lockfile.Rebuild.script pkg then return scripts
  if let .manifest data := disk then
    let found := explicit data registry
    if !found.isEmpty then return found
  return [("install",.str placeholder)]

structure Entry where
  node : Node
  identity : Subject
  scripts : Json.Fields
  deriving Repr

def Entry.display (e : Entry) : String × String :=
  ScriptIdentity.display e.identity e.node.name e.node.version

def label (name version : String) :=
  (if name.isEmpty then "<unknown>" else name) ++ (if version.isEmpty then "" else "@" ++ version)

def describe (scripts : Json.Fields) : String :=
  String.intercalate "; " (scripts.map fun (name,cmd) => name ++ ": " ++ Inspect.asString cmd)

inductive Reason where
  | absent | noScripts
  deriving DecidableEq, Repr

def reason (ctx : Package.Spec.Context) (entries : List Entry) (key : String) (value : Json) :
    Option Reason := Id.run do
  if (Package.Spec.parse ctx key).toOption.isNone then return none
  let matched := entries.filter fun e => matchesKey e.identity key (value == .bool false)
  if matched.isEmpty then return some .absent
  if matched.all (·.scripts.isEmpty) then return some .noScripts
  return none

structure Removal where
  key : String
  value : Json
  why : Reason
  deriving Repr

def prune (ctx : Package.Spec.Context) (entries : List Entry) (policy : Json.Fields) :
    Json.Fields × List Removal :=
  policy.foldr (fun (key,value) (keep,removed) =>
    match reason ctx entries key value with
    | some why => (keep,⟨key,value,why⟩ :: removed)
    | none => ((key,value) :: keep,removed)) ([],[])

end Vnpm.Lifecycle.Review
