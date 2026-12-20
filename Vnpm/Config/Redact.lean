namespace Vnpm.Config

def protectedKeys : List String :=
  ["auth", "authToken", "certfile", "email", "keyfile", "password", "username"]

def protectedKey (key : String) : Bool :=
  key.startsWith "_" || protectedKeys.contains key ||
    (key.startsWith "//" && (key.contains ":_" ||
      protectedKeys.any (fun name => key.endsWith (":" ++ name))))

private def hidePassword (rest : String) : String := Id.run do
  let authority := (rest.takeWhile fun (c : Char) => !c.isWhitespace && !"/?#\"".contains c).toString
  let fields := authority.splitOn "@"
  if fields.length < 2 then return rest
  let user := String.intercalate "@" fields.dropLast
  let host := fields.getLast?.getD ""
  let parts := user.splitOn ":"
  if parts.length < 2 || (String.intercalate ":" parts.tail).isEmpty then return rest
  return parts.headD "" ++ ":***@" ++ host ++ (rest.drop authority.length).toString

private def hidePasswords (text : String) : String :=
  match text.splitOn "://" with
  | [] => ""
  | head :: parts => String.intercalate "://" (head :: parts.map hidePassword)

private def word (c : Char) : Bool := c.isAlphanum || c == '_'

private def isSecret (token : String) : Bool := Id.run do
  let lower := token.toLower
  let n := if lower.startsWith "npm_" then 4 else if lower.startsWith "npms_" then 5 else 0
  let body := (token.drop n).toString
  return n != 0 && 36 <= body.length && body.length <= 48 && body.toList.all Char.isAlphanum

private def isUuid (input : List Char) : Bool :=
  let parts := (String.ofList (input.take 36)).splitOn "-"
  parts.map String.length == [8,4,4,4,12] &&
    parts.all (·.toList.all fun c => c.isDigit || ('a' ≤ c.toLower && c.toLower ≤ 'f')) &&
    !(input[36]?.any word)

private def scrub (keepIds : Bool) : List Char → String → String
  | [], acc => acc
  | c :: rest, acc =>
    if !word c then scrub keepIds rest (acc.push c)
    else if !keepIds && isUuid (c :: rest) then scrub keepIds (rest.drop 35) (acc ++ "***")
    else
      let letters := rest.takeWhile word
      let token := String.ofList (c :: letters)
      scrub keepIds (rest.drop letters.length) (acc ++ if isSecret token then "npm_***" else token)
termination_by chars _ => chars.length
decreasing_by all_goals simp <;> omega

def redact (text : String) : String :=
  scrub false (hidePasswords text).toList ""

/-- A public trust identifier is displayed literally. Credentials and
    passwords still receive the normal treatment. -/
def publicIds (text : String) : String :=
  scrub true (hidePasswords text).toList ""

end Vnpm.Config
