import Vnpm.Data.Json

namespace Tests.Json

open Vnpm

def run : IO Unit := do
  -- package.json iteration order matters for did-you-mean, pkg get and run.
  let source := "{\"z\":true,\"11\":1,\"3\":2,\"01\":[],\"a\":null,\"z\":\"last\"}"
  let .ok value := Json.parse source | throw <| IO.userError "valid object rejected"
  unless value.render == "{\"3\":2,\"11\":1,\"z\":\"last\",\"01\":[],\"a\":null}" do
    throw <| IO.userError s!"enumeration: {value.render}"
  unless (Json.put "z" (.str "new") value.fields).map Prod.fst ==
      ["3", "11", "z", "01", "a"] do throw <| IO.userError "updated key moved"
  for text in [source, "{\"a\":[true,null,\"a\\nb\",{\"b\":-13.51}]}",
      "[\"\\uD83D\\uDE00\", \"测试\", \"\\t\"]", "{}", "[]", "null"] do
    let .ok j := Json.parseFile ("\uFEFF" ++ text) | throw <| IO.userError "file BOM"
    for indent in ["", "  ", "\t"] do
      let .ok parsed := Json.parse (j.render indent) | throw <| IO.userError "round-trip parse"
      unless parsed == j do throw <| IO.userError "JSON round trip changed values"
  for input in ["", "{}{}", "1.0e", "[1,]", "{\"a\"}", "[", "null true", "truex"] do
    unless (Json.parse input).toOption.isNone do throw <| IO.userError s!"accepted {input}"
  unless (Json.parse "[[]]" 1).toOption.isNone do throw <| IO.userError "depth limit"
  IO.println "Ordered JSON tests passed."

end Tests.Json
