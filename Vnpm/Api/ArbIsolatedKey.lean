import Vnpm.Api.Protocol
import Vnpm.Install.Isolated.Key

namespace Vnpm.Api.ArbIsolatedKey
open Install.Isolated

def item : Json → Option KeyEntry
  | .arr [.str name,.str version,.str source,patch,.arr children] => do
    let patch ← match patch with
      | .null => some none
      | .str value => some (some value)
      | _ => none
    let keys ← children.mapM Json.string?
    return ⟨keyId name version,keySource source patch,keys⟩
  | _ => none

def text (rows : List KeyEntry) : Result := do
  let entries : Graph.Map KeyEntry :=
    .ofList (rows.zipIdx.map fun (row,i) => (toString i,row))
  let .ok found := visitUsing (fun key => entries[key]?) "0" "" {} rows.length
    | throw invalid
  if found.seen.size != rows.length then throw invalid
  return .str found.render

def key (name version : String) (patched : Bool) (encoded : String) : Result := do
  let some digest := Binary.decode64 encoded | throw invalid
  if digest.size != 16 then throw invalid
  return .str (renderKey (keyId name version) digest patched)

def plan : Json → Result
  | .arr [.str "text",.arr rows] => do
    let some entries := rows.mapM item | throw invalid
    text entries
  | .arr [.str "key",.str name,.str version,.bool patched,.str digest] =>
    key name version patched digest
  | _ => .error invalid

end Vnpm.Api.ArbIsolatedKey
