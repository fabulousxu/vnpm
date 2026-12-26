import Vnpm.Install.GlobalLayout
import Vnpm.Install.Save

namespace Vnpm.Install.Link

open Config Package

def requested (cwd project : String) (args : List String) :=
  args.filter (fun raw => Path.absolute cwd raw != project)

def save (cfg : Layers) : Bool :=
  ((cfg.find "save").any (·.1 != .defaults) && cfg.flag "save") ||
    ["save-optional","save-peer","save-dev","save-prod"].any cfg.flag

/-- link always makes links. Preserve the other options, including the
    original source of --save. -/
def config (cfg : Layers) (globalMode : Bool) : Layers :=
  let cli := cfg.atSource .cli
  let flags := [("install-links", Value.flag false), ("global", .flag globalMode)]
  cfg.set .cli {cli with bindings := flags ++ cli.bindings}

/-- The npm-package-arg Result returned by npa() has rawSpec and fetchSpec,
    but no version property. npm link therefore matches by top-level name,
    also for a requested range or a tag. -/
def missing (children : List String) (args : List Spec.Result) : List Spec.Result :=
  args.filter (fun a => !a.request.name.any children.contains)

/-- Only dependency names may be appended to the global package directory,
    even if an installed manifest supplied the name instead of npa. -/
def slot (modules name : String) : Option String := do
  if !Package.Name.validOld name || !BinLinks.safe name then none
  return modules ++ "/" ++ name

inductive Access where
  | project
  | explicitRoot
  | readOnly
  deriving Repr, BEq, DecidableEq

def access (project real : String) (authorized : List String) : Access :=
  if real == project || real.startsWith (project ++ "/") then .project
  else if authorized.contains real then .explicitRoot
  else .readOnly

/-- Rebase only the physical script. The link itself must still be
    published below the project and point through the installed slot. -/
def binSource (project : String) (row : BinLinks.Owned) (authorized : List String) :
    Option (Access × BinLinks.Entry) := do
  let how := access project row.owner authorized
  if how == .project then return (.project, row.entry)
  guard row.linked
  let script ← GlobalLayout.relativeScript row.owner (Path.absolute project row.entry.script)
  return (how,{row.entry with script})

def localSettings (cfg : Layers) (s : Resolver.Settings) : Resolver.Settings :=
  {s with prune := false, save := save cfg}

end Vnpm.Install.Link
