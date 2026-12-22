import Vnpm.Api.Protocol

namespace Vnpm.Api.Calls

inductive Step where
  | invoke (method : String) (args : Json)
  | close
  deriving Repr

/-- A single serial client. Every frame carries its decimal position,
    including the final close. An application error consumes a position,
    a protocol error terminates the connection. -/
def parse (n : Nat) (tag : String) (data : Json) : Option Step :=
  match tag, data with
  | "call", .arr [.str id, .str method, args] =>
    if id == toString n then some (.invoke method args) else none
  | "close", .str id => if id == toString n then some .close else none
  | _, _ => none

def reply (n : Nat) (result : Result) := Json.arr [.str (toString n), answer result]

def closed (n : Nat) := Json.arr [.str (toString n)]

end Vnpm.Api.Calls
