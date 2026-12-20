import Vnpm.Data.Uri

namespace Vnpm.Form

/-- URLSearchParams uses the form percent-encode set and '+' for spaces. -/
def encode (value : String) : String :=
  (Uri.escape value "!\"#$%&'()+,/:;<=>?@[\\]^`{|}~").replace "%20" "+"

def query (fields : List (String × String)) : String :=
  String.intercalate "&" (fields.map fun (k, v) => encode k ++ "=" ++ encode v)

def decode (raw : String) : String :=
  let text := raw.replace "+" " "
  (Uri.decode text).getD text

def parse (text : String) : List (String × String) :=
  ((text.splitOn "&").take 1000).filterMap fun part => do
    guard (!part.isEmpty)
    let k :: vs := part.splitOn "=" | none
    return (decode k, decode (String.intercalate "=" vs))

def get (fields : List (String × String)) (key fallback : String) : String :=
  match fields.filterMap fun (k, v) => if k == key then some v else none with
  | [] => fallback
  | values => String.intercalate "," values

end Vnpm.Form
