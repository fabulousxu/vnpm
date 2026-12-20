import Vnpm.Proofs.ExecCommand
import Lean.Data.Json

namespace Tests.ExecCommand

open Vnpm Exec

def probe (text : String) : Lean.Json := Id.run do
  let .ok input := Json.parse text | return .null
  if let some pkg := input.get? "manifest" then return Lean.toJson (bin pkg)
  let args := (input.get "args").items.filterMap (·.string?)
  match invocation (input.text "shell") (input.text "call") args with
  | .ok i => return Lean.Json.arr #[Lean.toJson i.script, Lean.toJson i.args]
  | .error e => return Lean.toJson ["error",e.code,e.message]

def run : IO Unit := do
  let alias := Json.obj [("name",.str "p"),("bin",.obj [("a",.str "f"),("p",.str "f")])]
  let named := alias.set "name" (.str "@org/p") |>.set "bin" (.obj [("a",.str "f"),("p",.str "p")])
  unless bin alias == some "a" && bin named == some "p" && (bin (named.erase "name")).isNone &&
      (bin (.obj [])).isNone do
    throw (IO.userError "exec alias and scoped bin selection")
  for word in ["","simple","a b","'","'q'", "a'b''c","$npm_command", "A=1","x; echo bad","x\ny","🦭"] do
    unless readLiteral (literal word) == some word do throw (IO.userError "POSIX executable quoting")
  let ctx := Package.Spec.Context.mk "/root" "/home"
  let n := Graph.Node.create "/root" "node_modules/p" (.obj [("name",.str "p"),("version",.str "1.2.3")])
  for (spec,localHit,cacheHit) in [("p",true,false), ("p@*",true,true), ("p@^1",true,false),
      ("p@1.2.3",true,true), ("p@1.2.4",false,false), ("p@latest",false,false), ("q",false,false)] do
    let .ok s := Package.Spec.parse ctx spec | throw (IO.userError "package request")
    unless matchesRequest s false false n == localHit && matchesRequest s true false n == cacheHit &&
        !matchesRequest s false true {n with parent := some ""} do
      throw (IO.userError ("exec local and cached versions " ++ spec))
  IO.println "Exec bin precedence, POSIX quoting, shallow and cached version choices passed."

end Tests.ExecCommand
