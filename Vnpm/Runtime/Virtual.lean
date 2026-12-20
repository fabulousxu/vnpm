import Vnpm.Graph.Virtual
import Vnpm.Runtime.Lockfile
import Vnpm.Runtime.Workspaces

namespace Vnpm.Runtime

open Graph Config

def graphMembers (opts : Graph.Options) (pkg : Json) : IO (Except Graph.Error Graph.Options) := do
  match ← workspaceMap opts.root pkg with
  | .ok ms => return .ok {opts with workspaces := ms.map fun m => (m.name, m.path)}
  | .error (.duplicate msg) => return .error ⟨"EDUPLICATEWORKSPACE", msg⟩
  | .error (.config msg) => return .error ⟨"EWORKSPACESCONFIG", msg⟩
  | .error (.invalidManifest _ msg) => return .error ⟨"EJSONPARSE", msg⟩
  | .error (.io msg) | .error (.noneFound msg) => return .error ⟨"", msg⟩

def normalizedAt (dir : String) : IO (Option Json) := do
  let .ok pkg ← readPackage dir | return none
  let .ok pkg ← (normalizedPackage dir pkg).toBaseIO | return none
  return some pkg

def linkManifests (opts : Graph.Options) (state : Lockfile.State) : IO (Map Json) := do
  let packages := Std.HashMap.ofList state.packages.fields
  let mut localPkgs : Map Json := {}
  for (_, info) in state.packages.fields do
    if !Package.Update.truthy (info.get "link") then continue
    let target := Virtual.destination opts.root info
    if localPkgs.contains target || !packages.contains target then continue
    if let some pkg ← normalizedAt (Path.absolute opts.root target) then
      localPkgs := localPkgs.insert target pkg
  return localPkgs

def virtualFrom (opts : Graph.Options) (state : Lockfile.State) : IO (Except Graph.Error Tree) := do
  if let .error e := Lockfile.requireVirtual state then return .error e
  let pkg := (← normalizedAt opts.root).getD (state.packages.get "" (.obj []))
  let opts ← match ← graphMembers opts pkg with
    | .error e => return .error e
    | .ok opts => pure opts
  let localPkgs ← linkManifests opts state
  return Virtual.build opts state pkg localPkgs

def loadVirtual (opts : Graph.Options) (lockOptions : Lockfile.Options := {}) :
    IO (Except Graph.Error Tree) := do
  match ← loadLock opts.root opts.home lockOptions with
  | .error e => return .error e
  | .ok state => virtualFrom opts state

end Vnpm.Runtime
