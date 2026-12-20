import Vnpm.Install.Isolated.Key

namespace Vnpm.Runtime.Isolated

open Install.Isolated Graph

def shake (text : String) : IO ByteArray := do
  let result ← IO.Process.binOutput {
    cmd := "/usr/bin/openssl", args := #["dgst","-shake256","-xoflen","16","-binary"],
    inheritEnv := false } (some text.toUTF8)
  if result.exitCode != 0 || result.stdout.size != 16 then
    throw (IO.userError "SHAKE256 store key backend failed")
  return result.stdout

def keys (g : View) : IO (Except Graph.Error (Graph.Map String)) := do
  let mut table : Graph.Map String := {}
  for loc in g.members ++ g.external do
    let some node := g.tree.node? loc | return .error ⟨"EINVALIDTREE","Unknown store package"⟩
    let text ← match keyText g loc with
      | .error e => return .error e
      | .ok value => pure value
    let key := storageKey g node (← shake text)
    if !keyShape key then return .error ⟨"EINSTALL","Unsafe store key: " ++ key⟩
    table := table.insert loc key
  return .ok table

end Vnpm.Runtime.Isolated
