import Vnpm.Api.PackStore
import Vnpm.Audit.Advisory

namespace Vnpm.Api.ArbReportCache
open Audit

structure Job where
  root : String
  key : String
  text : Option String

def job (root name id : String) (data : Json) : Except Error Job := do
  PackStore.location root
  if name.isEmpty || id.isEmpty then throw invalid
  let key := Advisory.cacheKey name id
  match data with
  | .null => return ⟨root,key,none⟩
  | .str text =>
    let .ok (.obj obj) := Json.parse text | throw invalid
    let row := Json.obj obj
    if row.get "name" != .str name || row.get "id" != .str id then throw invalid
    return ⟨root,key,some text⟩
  | _ => throw invalid

def decode : Json → Except Error Job
  | .arr [.str root,.str name,.str id,data] => job root name id data
  | _ => .error invalid

def execute {m : Type → Type} [Monad m] (request : Json) (validate : String → m Bool)
    (read : String → String → m Result) (write : String → String → String → m Result) :
    m Result := do
  let .ok j := decode request | return .error invalid
  if !(← validate j.root) then
    return .error {code := "EUNSAFECACHE",message := "Invalid report cache directory"}
  match j.text with
  | none => read j.root j.key
  | some text => write j.root j.key text

def plan : Json → Result
  | .arr [.str name,.str id] => .ok (.str (Advisory.cacheKey name id))
  | _ => .error invalid

end Vnpm.Api.ArbReportCache
