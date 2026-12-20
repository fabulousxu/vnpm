import Vnpm.Package.Query

namespace Tests.Query

open Vnpm Vnpm.Package.Query

def run : IO Unit := do
  -- test/lib/utils/queryable.js "bracket lovers", "set arrays", "forbidden keys".
  let .ok data := Json.parse "{\"scripts\":{\"a.b\":\"test\"},\"list\":[{\"name\":\"a\"}]}" |
    throw (IO.userError "fixture")
  let .ok fields := read data ["scripts[a.b]", "list.name", "missing"] |
    throw (IO.userError "query")
  unless fields == [("scripts[a.b]", some (.str "test")), ("list[0].name", some (.str "a"))] do
    throw (IO.userError "brackets and array projection")
  let .ok extended := write data "list[].name" (some (.str "b")) |
    throw (IO.userError "append failed")
  let .ok result := write extended "list[0]" none | throw (IO.userError "delete failed")
  unless result.get "list" == Json.arr [.obj [("name", .str "b")]] do
    throw (IO.userError "array splice")
  for key in ["__proto__", "scripts.constructor", "list[0][prototype]"] do
    for value in [some (Json.str "blocked"), none] do
      let .error err := write data key value true | throw (IO.userError "forbidden key")
      unless err.code == "EFORBIDDENKEY" do throw (IO.userError "wrong key error")
  let .error invalid := read data ["list[]"] | throw (IO.userError "read append")
  unless invalid == emptyBracket do throw (IO.userError "syntax error")
  let .error limit := assignArray [] "2147483647" (some .null) |
    throw (IO.userError "unbounded sparse allocation")
  unless limit.code == "ERANGE" do throw (IO.userError "missing resource limit")
  IO.println "Package query, array edit and forbidden key tests passed."

end Tests.Query
