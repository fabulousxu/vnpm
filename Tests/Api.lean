import Vnpm.Runtime.Api

namespace Tests.Api

open Vnpm Vnpm.Api

def request (name : String) (data : Json) : IO Json := do
  let frame := Json.arr [.str "vnpm/1",.str name,data]
  let .ok (operation,payload) := decode frame.render.toUTF8 | throw (IO.userError "API decoding")
  let .ok result ← Runtime.Api.dispatch operation payload | throw (IO.userError "API dispatch")
  let some text := String.fromUTF8? (encode (.ok result)) | throw (IO.userError "API bytes")
  let .ok answer := Json.parse text | throw (IO.userError "API JSON")
  unless answer == .arr [.str "vnpm/1",.bool true,result] do throw (IO.userError "API envelope")
  return result

def values : IO Unit := do
  let url := Json.arr [.str "string",.str "https:",.bool true]
  let object := Json.arr [.str "other",.str "http:",.bool true]
  let nested := Json.arr [.str "array",.str "http:",.bool true]
  let absent := Json.arr [.str "other",.str "http:",.bool false]
  let data := fun xs => Json.arr [.bool true,.bool true,.arr xs]
  let valid := fun xs => request "fund.isValidFunding" (data xs)
  unless (← request "fund.normalizeFunding" (data [object,.null,url,nested])) ==
      .arr [.str "reuse",.str "hole",.str "wrap",.str "reuse"] &&
      (← valid []) == .bool true && (← valid [url,.null,object]) == .bool true &&
      (← valid [object,nested]) == .bool false && (← valid [absent]) == .bool false do
    throw (IO.userError "funding source plan")
  for raw in ["", "{}", "[1,2,3]", "[\"vnpm/2\",\"fund.isValidFunding\",null]"] do
    unless (decode raw.toUTF8).isOk == false do throw (IO.userError "invalid API frame")
  for arg in [Json.null, data [.arr []], data [.arr [.str "unknown",.str "https:",.bool true]]] do
    let .error err ← Runtime.Api.dispatch "fund.normalizeFunding" arg | throw (IO.userError "invalid slot")
    unless err.code == "EAPIPROTOCOL" do throw (IO.userError "invalid slot accepted")

def run : IO Unit := do
  values

end Tests.Api
