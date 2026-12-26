import Vnpm.Runtime.GitSource
import Vnpm.Runtime.Tarball
import Vnpm.Registry.SourcePolicy
import Vnpm.Runtime.Trees
import Vnpm.Runtime.OpenUrl
import Vnpm.CLI.Funding

namespace Vnpm.Fund

open Vnpm.Runtime CLI Config Graph Graph.Funding

def usage (value : String) := "`npm fund [<package-spec>] --which=" ++ value ++ "`"

def title (source : Json) : String :=
  let kind := source.text "type"
  (if kind.isEmpty then "Funding" else kind ++ " funding") ++ " available at the following URL"

def ambiguous (sources : List Json) (which : Option Nat) : String :=
  let first := (which.map fun n => s!"--which={n} is not a valid index").toList
  let rows := sources.mapIdx fun i src => s!"{i + 1}: {title src}: {src.text "url"}"
  let hint := "Run " ++ usage "1" ++ ", for example, to open the first funding URL listed in that package"
  String.intercalate "\n" (first ++ rows ++ [hint])

def choose (sources : List Json) (which : Option Nat) : Option Json :=
  match which with
  | some (i + 1) => sources[i]?
  | some 0 => none
  | none => if sources.length == 1 then sources.head? else none

def presentWith {m : Type → Type} [Monad m] (cfg : Layers) (arg : String) (which : Option Nat)
    (pkg : Json) (notice : String) (launch : String → String → m CLI.Result) : m CLI.Result := do
  let urls := sources (pkg.get "funding")
  let result ← if urls.isEmpty then
      pure (commandError cfg "ENOFUND" ("No valid funding method available for: " ++ arg))
    else if let some selected := choose urls which then
      launch (selected.text "url") (title selected)
    else pure (.output (ambiguous urls which))
  return {result with stderr := notice ++ result.stderr}

def present (loaded : Loaded) (arg : String) (which : Option Nat) (pkg : Json) (notice : String) :
    IO CLI.Result :=
  presentWith loaded.config arg which pkg notice fun url label =>
    openURL loaded.config url label loaded.terminal

def showSpec (loaded : Loaded) (tree : Tree) (arg : String) (which : Option Nat) : IO CLI.Result := do
  let cfg := loaded.config
  let ctx : Package.Spec.Context := ⟨tree.opts.root, tree.opts.home⟩
  let spec ← match Package.Spec.parse ctx arg with
    | .ok spec => pure spec
    | .error e => return commandError cfg e.code e.message
  let (pkg, notice) ← match metadata tree spec with
    | some pkg => pure (pkg, "")
    | none =>
      if let some denied := Registry.SourcePolicy.check cfg spec then
        let msg := denied.summary ++ (if denied.detail.isEmpty then "" else "\n" ++ denied.detail)
        let error := commandError cfg denied.code msg
        let text := jsonError denied.code denied.summary denied.detail
        return {error with stdout := if cfg.flag "json" then text else ""}
      if let .path dir := spec.source then
        if !dir.archive then return ← present loaded arg which ((← readPackage dir.fetch).toOption.getD .null) ""
      let cl ← match ← HttpClient.client loaded "fund" with
        | .error e => return commandError cfg e.code e.message
        | .ok cl => pure cl
      let result ← if let some (target, _) := spec.registryTarget? then cl.manifest target
        else if let .path file := spec.source then cl.fileManifest file
        else if let .remote url := spec.source then cl.remoteManifest spec url
        else if let .git _ := spec.source then cl.gitManifest spec
        else pure (.ok ⟨.null, ""⟩)
      match result with
      | .ok packet => pure (packet.data, packet.notice)
      | .error err => pure (.null, err.notice)
  present loaded arg which pkg notice

def run (loaded : Loaded) (args : List String) : IO CLI.Result := do
  let cfg := loaded.config
  let raw := cfg.string "which"
  let index := ((raw.splitOn ".").headD "").toNat?
  if !raw.isEmpty && index.getD 0 < 1 then
    return commandError cfg "EFUNDNUMBER" (usage "fundingSourceNumber" ++ " must be given a positive integer")
  if cfg.isGlobal then return commandError cfg "EFUNDGLOBAL" "`npm fund` does not support global packages"
  let project ← match ← projectTree loaded "fund" (allowVirtual := false) with
    | .error e => return e
    | .ok project => pure project
  if let some arg := args.head?.filter (!·.isEmpty) then return ← showSpec loaded project.tree arg index
  match readTree project.tree project.selected with
  | .error e => return commandError cfg e.code e.message
  | .ok data =>
    if cfg.flag "json" then return .output (data.render "  ")
    let formatted := CLI.Funding.human data (cfg.flag "unicode") cfg.stdoutColor
      (project.tree.nodes.size + 1)
    match formatted with
    | .error e => return commandError cfg e.code e.message
    | .ok text => return .output text

end Vnpm.Fund
