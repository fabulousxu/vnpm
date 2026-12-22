import Vnpm.Lifecycle.Shell
import Vnpm.Package.Normalize
import Vnpm.Graph.Tree

namespace Vnpm.Exec

open Config Package Graph

def commandName (name : String) :=
  if name.startsWith "@" && !name.startsWith "@/" && name.contains '/' then
    String.intercalate "/" (name.splitOn "/").tail else name

/-- Choose using the normalized bin map. A set of aliases for a single
    target takes precedence over the unscoped package name. -/
def selectBin {α : Type} [BEq α] (entries : List (String × α)) (wanted : Option String)
    (present : α → Bool) : Option String := do
  let (first,value) :: rest := entries | none
  if rest.all (·.2 == value) then return first
  let key := commandName (← wanted)
  if entries.any (fun (k,v) => k == key && present v) then some key else none

def bin (pkg : Json) : Option String :=
  selectBin (pkg.get "bin").fields (some (pkg.text "name")) Update.truthy

structure BinProbe where
  directory : String
  file : String
  deriving Repr, BEq

def binProbe (name path : String) : BinProbe :=
  let dir := Path.absolute path "node_modules/.bin"
  ⟨dir, Path.absolute dir name⟩

def localBins (start name : String) := (Path.ancestors start).map (binProbe name)

def encoded (c : Char) : List Char :=
  if c == '\'' then ['\'','\\','\'','\''] else [c]

/-- Unlike additional argv, the executable must be quoted even when
    it looks like a shell builtin or assignment. -/
def literal (name : String) : String :=
  String.ofList ('\'' :: name.toList.flatMap encoded ++ ['\''])

def shellBase (shell : String) : String :=
  let name := ((shell.replace "\\" "/").splitOn "/").getLast?.getD ""
  (name.toLower.dropSuffix ".exe").toString

def powershell (s : String) : String :=
  let chars := s.toList.flatMap fun c => if "'‘’‚‛".contains c then [c,c] else [c]
  "'" ++ String.ofList chars ++ "'"

def cmdName (s : String) : Except Spec.Error String := do
  if s.toList.any (fun c => "\"%!".contains c || c.toNat < 32) then
    throw ⟨"EINVALIDCOMMAND","Invalid executable name for cmd.exe: " ++ Json.quote s⟩
  return String.ofList (("\"" ++ s ++ "\"").toList.flatMap fun c =>
    if " ^&()<>|\";,*?=@".contains c then ['^',c] else [c])

structure Invocation where
  script : String
  args : List String := []
  deriving Repr, BEq

def invocation (shell call : String) (args : List String) : Except Spec.Error Invocation := do
  if !call.isEmpty then return ⟨call,args⟩
  let first :: rest := args | return ⟨shell,[]⟩
  match shellBase shell with
  | "cmd" => return ⟨← cmdName first,rest⟩
  | "powershell" | "pwsh" =>
    return ⟨"& " ++ String.intercalate " " (args.map powershell),[]⟩
  | _ => return ⟨literal first,rest⟩

def conflicts (call : String) (args : List String) := !call.isEmpty && !args.isEmpty

def swap (args packages : List String) := !args.isEmpty && packages.isEmpty

def immediate (call : String) (args packages : List String) :=
  call.isEmpty && args.isEmpty && packages.isEmpty

structure Search where
  direct : Option String := none
  packages : List String := []
  replace : Bool := false
  own : Bool := false
  deriving Repr, BEq

/-- The caller's package list has priority. When inferring a command,
    a project bin beats an executable on PATH and installs as a link. -/
def search (args inputs : List String) (project binary : Option String) : Search :=
  if !swap args inputs then {packages := inputs}
  else match project,binary with
    | some path,_ => {packages := [path], own := true}
    | _,some path => {direct := some path}
    | none,none => {packages := [args.headD ""], replace := true}

def substitute (args : List String) (pkg : Json) : Except Spec.Error (List String) := do
  let some name := bin pkg | throw ⟨"","could not determine executable to run"⟩
  return name :: args.tail

/-- Directory cache identities are absolute paths. Other requests keep
    their spelling, including aliases and ranges. -/
def canonical (ctx : Spec.Context) (raw : String) : Except Spec.Error String := do
  let spec ← Spec.parse ctx raw
  if let .path file := spec.source then
    if !file.archive then return file.fetch
  return raw

def selectByName (spec : Spec.Result) (cache : Bool) :=
  spec.registry && spec.type != "tag" && !(cache && spec.request.name == some spec.request.raw)

structure PackageView where
  name : String
  version : String
  pid : String
  top : Bool
  resolved : String
  realpath : String
  deriving Repr

def view (n : Node) : PackageView :=
  ⟨n.packageName,n.pkg.text "version",n.pkgid,n.isTop,n.pkg.text "resolved",n.realpath⟩

def byName (spec : Spec.Result) (cache shallow : Bool) (p : PackageView) : Bool :=
  let req := spec.request
  selectByName spec cache && (!shallow || p.top) && req.name == some p.name &&
    (req.rawSpec == "*" || (spec.type == "version" && p.pid == req.raw) ||
      (!cache && (SemVer.Range.parse req.rawSpec).any (·.satisfies p.version)))

def bySource (spec : Spec.Result) (cache : Bool) (pkg : Json) (p : PackageView) : Bool :=
  let url := pkg.text "_resolved"
  !selectByName spec cache && (cache || spec.type != "directory") &&
    p.name == pkg.text "name" && !url.isEmpty && (p.resolved == url || p.realpath == url)

def matchesRequest (spec : Spec.Result) (cache shallow : Bool) (n : Node) : Bool :=
  byName spec cache shallow (view n)

def matchesManifest (spec : Spec.Result) (cache : Bool) (pkg : Json) (n : Node) : Bool :=
  bySource spec cache pkg (view n)

end Vnpm.Exec
