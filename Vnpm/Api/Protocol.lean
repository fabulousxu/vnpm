import Vnpm.Data.Json

namespace Vnpm.Api

/-- One call per process. No argument or response is carried in argv.
    Both endpoints limit the encoded size, including the envelope. -/
def limit : Nat := 64 * 1024 * 1024

structure Error where
  message : String
  name : String := "Error"
  code : String := ""
  details : Json.Fields := []
  deriving Repr

abbrev Result := Except Error Json

def invalid : Error := {message := "Invalid vnpm API request", code := "EAPIPROTOCOL"}
def tooLarge : Error := {message := "vnpm API frame too large", code := "EAPISIZE"}
def unknown : Error := {message := "Unknown vnpm API operation", code := "EAPIMETHOD"}

def Error.json (e : Error) : Json :=
  .obj [("name",.str e.name),("message",.str e.message),("code",.str e.code),("details",.obj e.details)]

def answer : Result → Json
  | .ok v => .arr [.str "vnpm/1",.bool true,v]
  | .error e => .arr [.str "vnpm/1",.bool false,e.json]

def unpack : Json → Except Error (String × Json)
  | .arr [.str "vnpm/1",.str name,data] => .ok (name,data)
  | _ => .error invalid

def decode (data : ByteArray) : Except Error (String × Json) := do
  if data.size > limit then throw tooLarge
  let some text := String.fromUTF8? data | throw invalid
  let .ok frame := Json.parse text | throw invalid
  unpack frame

def encode (result : Result) : ByteArray :=
  let raw := (answer result).render.toUTF8
  if raw.size > limit then (answer (.error tooLarge)).render.toUTF8 else raw

end Vnpm.Api
