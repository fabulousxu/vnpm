import Vnpm.Exec.Git
import Vnpm.Exec.Interaction
import Vnpm.Runtime.Diff

namespace Vnpm.Runtime.ExecCommand

open CLI Config Graph Vnpm.Exec

structure RunAt where
  /-- Project used for installed packages and the child package environment. -/
  root : String
  /-- Search for a matching local bin definition here, then in root. -/
  pkgPath : String
  /-- First ancestor to scan for node_modules/.bin. -/
  binRoot : String
  cwd : String
  workspace : Option String := none
  globalBin : Option String := none

structure Context where
  loaded : Loaded
  session : Script.Session
  location : RunAt
  policy : Lifecycle.AllowScripts.Resolution
  manifests : IO.Ref (Graph.Map Exec.Git.Manifest)
  call : String := ""

def Context.cfg (s : Context) := s.loaded.config
def Context.ctx (s : Context) : Package.Spec.Context := ⟨s.loaded.ctx.cwd,s.loaded.ctx.home⟩

def location (loaded : Loaded) (member : Option Target) (init := false) : RunAt :=
  let paths := loaded.paths
  let root := paths.localPrefix
  let cwd := (member.map (·.path)).getD loaded.ctx.cwd
  let pkgPath := if init then loaded.ctx.cwd else (member.map (·.path)).getD root
  let binRoot := if !init && member.isSome then pkgPath
    else Path.parent loaded.moduleDir
  let globalBin := if !init && root != paths.globalPrefix then
    some (paths.binFor System.Platform.isWindows true) else none
  {root,pkgPath,binRoot,cwd,globalBin,workspace := member.bind (·.workspace)}

def shellExit (cfg : Layers) (code : UInt32) : Result :=
  let error := Json.obj [("error",.obj [("code",.num code.toNat),("summary",.str ""),("detail",.str "")])]
  {exitCode := code, stdout := if cfg.flag "json" then error.render "  " ++ "\n" else ""}

def banner (cfg : Layers) (target : RunAt) : String :=
  let color := cfg.stdoutColor
  let reset := paint color "0" "0"
  let whereAt := match target.workspace with
    | some name => "in workspace " ++ paint color "32" "39" name ++ " at location:\n"
    | none => " at location:\n"
  reset greeting ++ reset (whereAt ++ paint color "2" "22" target.cwd) ++
    paint color "1" "22" goodbye ++ "\n"

def run (c : Context) (args bins : List String) : IO Result := do
  let cfg := c.cfg
  let shell := Script.shellName cfg
  let cmd ← match invocation shell c.call args with
    | .error e => return commandError cfg e.code e.message
    | .ok cmd => pure cmd
  -- libnpmexec supports projects without a manifest (and with malformed
  -- manifests). The child still receives its actual runPath/package.json.
  let pkg := (← Script.load cfg c.location.root).toOption.getD (.obj [])
  match interaction shell cmd.script (← (← IO.getStdin).isTty) c.loaded.ctx.env with
  | .disabled =>
    Script.diagnostic (Install.Command.warning cfg "exec" disabledMessage)
    return {}
  | .introduce => Script.standard (banner cfg c.location)
  | .run => pure ()
  let result ← Script.invoke c.loaded c.session c.location.cwd pkg "npx" (.str cmd.script)
    cmd.args (bins := bins)
  match result with
  | .ok _ => return {}
  | .error err =>
    if c.session.command == "exec" then
      if let .status _ _ _ code := err then return shellExit cfg code
    return err.result cfg

abbrev Run := ExceptT Result IO

inductive Decision where
  | ready (args bins : List String)
  | install (req : InstallRequest)

def checked (cfg : Layers) (input : Except Package.Spec.Error α) : Run α :=
  ExceptT.mk (pure (input.mapError (fun e => commandError cfg e.code e.message)))

def manifest (c : Context) (spec : Package.Spec.Result) : Run Json := do
  let raw := spec.request.raw
  if let some cached := (← c.manifests.get)[raw]? then return cached.pkg
  let cl ← match ← HttpClient.client c.loaded c.session.command with
    | .error e => throw (commandError c.cfg e.code e.message)
    | .ok cl => pure cl.preferOnline
  let refs ← IO.mkRef []
  let inspect : GitSource.Observer := match spec.source with
    | .git g => {narrow := true, shallow := Package.GitRemote.defaultShallow g, advertise := refs.set}
    | _ => {}
  let (answer,notes) ← (DiffSource.manifest cl spec (git := inspect)).run.run ""
  Script.diagnostic notes
  let m ← match answer with
    | .error e => throw e
    | .ok m => pure m
  let pkg := if m.file.isSome then m.pkg.set "_from" (.str ("file:" ++ m.pkg.text "_resolved")) else m.pkg
  let grant ← match spec.source with
    | .git source => do
      let g := Package.GitHosted.transport source
      let agent ← if Package.GitRemote.explicitSSH g then IO.getEnv "SSH_AUTH_SOCK" else pure none
      let delays := Package.GitRetry.schedule (Package.GitRetry.read c.cfg)
      let some inspection := Exec.Git.inspected c.ctx.base g (pkg.text "_resolved") (← refs.get)
          agent (delays.getD []) | throw (commandError c.cfg "EGIT" "Invalid Git command resolution")
      pure (some inspection)
    | _ => pure none
  c.manifests.modify (·.insert raw {pkg,grant})
  return pkg

def direct (location : RunAt) (name : String) : IO (Option String) := do
  for probe in localBins location.binRoot name do
    if ← isFile probe.file then return some probe.directory
  if let some dir := location.globalBin then
    if ← isFile (dir ++ "/" ++ name) then return some dir
  return none

def own (c : Context) (cmd : String) : IO (Option String) := do
  -- Reading the active project's own bin definition is permitted even
  -- when installation of arbitrary directory dependencies is disabled.
  for dir in [c.location.pkgPath,c.location.root].eraseDups do
    if let .ok pkg ← Script.load c.cfg dir then
      if Package.Update.truthy ((pkg.get "bin").get cmd) then return some dir
  return none

def global (c : Context) (spec : Package.Spec.Result) (pkg : Json) (cmd : String) : IO (Option String) := do
  let some dir := c.location.globalBin | return none
  let opts := {graphOptions c.loaded with root := Path.absolute c.loaded.paths.globalPrefix "lib", global := true, extensionHost := none}
  let .ok tree ← loadActual opts | return none
  if (installed tree spec false true (some pkg)).isSome && (← isFile (dir ++ "/" ++ cmd)) then return some dir
  return none

def decide (c : Context) (args inputs : List String) : Run Decision := do
  let cfg := c.cfg
  if immediate c.call args inputs then return .ready [] []
  let probe := Exec.swap args inputs
  let cmd := args.headD ""
  let project ← if probe then own c cmd else pure none
  let binary ← if probe && project.isNone then direct c.location cmd else pure none
  let search := Exec.search args inputs project binary
  if let some path := search.direct then return .ready args [path]
  let swap := search.replace
  let self := search.own
  let mut yes := (cfg.get "yes").bind fun v => match v with
    | .flag b => some b
    | _ => none
  if self then yes := some true
  let names ← checked cfg (search.packages.mapM (canonical c.ctx))
  let opts := {graphOptions c.loaded with root := c.location.root}
  let tree ← match ← loadActual opts (inventory := true) with
    | .error e => throw (graphError cfg c.session.command opts.root e)
    | .ok tree => pure tree
  let mut missing := []
  let mut first := Json.null
  let mut command := args
  for raw in names, i in [:names.length] do
    let spec ← checked cfg (Package.Spec.parse ⟨opts.root,opts.home⟩ raw)
    if let some localNode := installed tree spec false false then
      if i == 0 then first := localNode.pkg
      continue
    let source := if self then {c with loaded.config := ownOptions cfg} else c
    let pkg ← manifest source spec
    if let some n := installed tree spec false false (some pkg) then
      if i == 0 then first := n.pkg
    else
      missing := {spec,pkg : Need} :: missing
      if i == 0 then first := pkg
  if swap then
    let spec ← checked cfg (Package.Spec.parse c.ctx (args.headD ""))
    if spec.type == "directory" then yes := some true
    command ← checked cfg (substitute args first)
    if !missing.isEmpty then
      if let some path ← global c spec first (command.headD "") then return .ready command [path]
  if missing.isEmpty then return .ready command []
  return .install ⟨names,missing.reverse,command,swap,self,yes⟩

end Vnpm.Runtime.ExecCommand
