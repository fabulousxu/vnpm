import Vnpm.Api.Protocol
import Vnpm.Registry.Submit

namespace Vnpm.Api.Request

open Vnpm.Registry

/-- Values held by the caller can have getters, custom serialization, or
    non-JSON values. The native plan refers to them by slot or option. -/
inductive Value where
  | missing
  | literal (data : Json)
  | argument (slot : Nat)
  | option (key : String)
  deriving Repr

def Value.json : Value → Json
  | .missing => .arr [.str "missing"]
  | .literal v => .arr [.str "literal",v]
  | .argument i => .arr [.str "argument",.num i]
  | .option key => .arr [.str "option",.str key]

inductive Reply where
  | json | ignore | pairs | items | search (detailed : Bool)
  deriving Repr, DecidableEq

def Reply.text : Reply → String
  | .json => "json"
  | .ignore => "ignore"
  | .pairs => "pairs"
  | .items => "items"
  | .search false => "package"
  | .search true => "detailed"

structure Plan where
  path : String
  options : Nat
  method : Option Submit.Method := none
  scope : Option String := none
  body : List (String × Value) := []
  query : Option Json := none
  reply : Reply := .json
  spec : Option String := none
  deriving Repr

def Plan.json (p : Plan) : Json :=
  .obj [("path",.str p.path),("options",.num p.options),
    ("method",(p.method.map (Json.str ∘ Submit.Method.text)).getD .null),
    ("scope",(p.scope.map Json.str).getD .null),
    ("body",.arr (p.body.map fun (key,v) => .arr [.str key,v.json])),
    ("query",p.query.getD .null),("reply",.str p.reply.text),
    ("spec",(p.spec.map Json.str).getD .null)]

def typeError (message : String) (code := "") : Error :=
  {name := "TypeError",code,message}

def segment (name : String) : Except Error Unit :=
  if name == "." || name == ".." then
    .error {code := "EINVALIDPATH", message := "Invalid registry path component"}
  else .ok ()

end Vnpm.Api.Request
