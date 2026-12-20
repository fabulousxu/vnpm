import Vnpm.Doctor.Permission
import Vnpm.Runtime.CacheVerify
import Vnpm.Runtime.RegistryManifest
import Vnpm.Commands.Ping

namespace Vnpm.Runtime.DoctorOps

open Vnpm.Doctor Config CLI HttpClient

def diagnostic (cfg : Layers) (level area text : String) : String :=
  logLines cfg level (paint (cfg.string "color" == "always") "94" "39" "doctor" ++ " " ++ area ++ " " ++ text)

/-- This fixed batch adapter exposes only lstat, owner comparison, access,
    and readdir. It does not recursively walk paths or execute file data. -/
private def observeScript : String :=
  "const f=require('node:fs'), {names,mask}=JSON.parse(f.readFileSync(0,'utf8'));" ++
  "process.stdout.write(JSON.stringify(names.map(p=>{" ++
  "let st;try{st=f.lstatSync(p)}catch(e){return e.code==='ENOENT'?{missing:true}:{statError:true}}" ++
  "let out={owned:process.getuid()===st.uid&&process.getgid()===st.gid};" ++
  "if(!st.isDirectory()&&!st.isFile())return out;" ++
  "try{f.accessSync(p,mask)}catch{out.denied=true;return out}" ++
  "if(st.isDirectory()){try{out.entries=f.readdirSync(p)}catch{out.readError=true}}" ++
  "return out})))"

def observe (ctx : Context) (mask : Nat) (names : Array String) : IO (Array Observation) := do
  if ctx.nodeExe == (← IO.appPath).toString then throw (IO.userError "Node executable not found")
  let input := Lean.Json.mkObj [("names", Lean.toJson names), ("mask", Lean.toJson mask)]
  let output ← IO.Process.output {
    cmd := ctx.nodeExe, args := #["--no-global-search-paths", "-e", observeScript], inheritEnv := false}
    (some input.compress)
  unless output.exitCode == 0 do throw (IO.userError "could not inspect file permissions")
  let .ok (.arr rows) := Json.parse output.stdout | throw (IO.userError "invalid file metadata")
  unless rows.length == names.size do throw (IO.userError "incomplete file metadata")
  return rows.toArray.map fun row =>
    let flag := fun k => row.get k == .bool true
    { missing := flag "missing", statError := flag "statError", owned := flag "owned"
      denied := flag "denied", readError := flag "readError"
      entries := (row.get "entries").items.filterMap Json.string? }

def permissions (loaded : Loaded) (c : Check) (req : Requirement) : IO Report := do
  let mut level := #[req.root]
  let mut problems := #[]
  for _ in [:512] do
    if level.isEmpty then break
    let observations ← observe loaded.ctx req.mask level
    let mut children := #[]
    for name in level, seen in observations do
      problems := problems ++ (issues req name seen).toArray
      for entry in seen.entries do
        children := children.push (Path.absolute name entry)
    level := children
  if !level.isEmpty then return ⟨c, .error "Permission scan exceeded directory depth limit", ""⟩
  let log := String.join (problems.toList.map fun p =>
    diagnostic loaded.config p.level "checkFilesPermission" p.text)
  return ⟨c, permission req problems.toList, log⟩

def git (loaded : Loaded) : IO Report := do
  let search := (loaded.ctx.env.lookup "PATH").getD ""
  for part in search.splitOn ":" do
    let file := Path.absolute (Path.absolute loaded.ctx.cwd part) "git"
    unless ← isFile file do continue
    let ok ← IO.Process.output {cmd := "/usr/bin/test", args := #["-x", file], inheritEnv := false}
    if ok.exitCode == 0 then return ⟨.git, .ok file, ""⟩
  let log := diagnostic loaded.config "warn" "getGitPath" "Error: not found: git"
  return ⟨.git, .error "Error: Install git and ensure it's in your PATH.", log⟩

def bin (loaded : Loaded) : Report :=
  let path := loaded.paths.globalPrefix ++ "/bin"
  let search := (loaded.ctx.env.lookup "PATH").getD ""
  let result := if search.contains path then .ok path else .error ("Error: Add " ++ path ++ " to your $PATH")
  ⟨.bin, result, ""⟩

def verify (cl : Client) : IO Report := do
  let stats ← DiskCache.verifyAll cl.cachePath
  let warn := diagnostic cl.cfg "warn" "verifyCachedFiles"
  let mut log := ""
  if stats.corrupt > 0 then log := log ++ warn s!"Corrupted content removed: {stats.corrupt}"
  if stats.reclaimed > 0 then
    log := log ++ warn s!"Content garbage-collected: {stats.reclaimed} ({stats.removed} bytes)"
  if stats.missing > 0 then log := log ++ warn s!"Missing content: {stats.missing}"
  if !log.isEmpty then log := log ++ warn "Cache issues have been fixed"
  return ⟨.verify, .ok s!"verified {stats.verified} tarballs", log⟩

end Vnpm.Runtime.DoctorOps
