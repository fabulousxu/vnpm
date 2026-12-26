import Vnpm.Runtime.RegistryPrompt
import Vnpm.Registry.Login
import Vnpm.Data.Space
import Vnpm.Data.Utf16

namespace Vnpm.Runtime.UserInput

open Config CLI RegistryAPI

/-- npm-user-validate uses JavaScript string length and the pattern
    ^[^@]+@.+\..+$. Only the first @ separates the two parts. -/
def validateEmail (value : String) : Option String := Id.run do
  if Utf16.length value > 254 then
    return some "Email length must be less then or equal to 254 characters long"
  let invalid := some "Email must be an email address"
  let name :: host := value.splitOn "@" | return invalid
  let tail := (String.intercalate "@" host).toList
  if name.isEmpty || tail.any (fun c => [10,13,0x2028,0x2029].contains c.toNat) ||
      !(tail.drop 1).dropLast.contains '.' then return invalid
  return none

inductive Answer where
  | accept (value : String)
  | retry (prior : String) (warning : Option String)

/-- Submitted defaults are revalidated, and trimming happens only on success. -/
def decideAnswer (validate : String → Option String) (prior answer : String) : Answer :=
  let value := if answer.isEmpty then prior else answer
  if value.isEmpty then .retry "" none else
    match validate value with
    | some msg => .retry value (some msg)
    | none => .accept (JS.trim value)

/-- read-user-info has the same retry loop for usernames and email. The reader
    can report cancellation or EOF through the caller's monad. -/
def readValidated {m : Type → Type} [Monad m] (validate : String → Option String)
    (read : String → m String) (warn : String → m Unit) (initial : String) : m String := do
  let mut prior := initial
  repeat
    match decideAnswer validate prior (← read prior) with
    | .accept value => return value
    | .retry next message =>
      if let some msg := message then warn msg
      prior := next
  return prior

def email {m : Type → Type} [Monad m] (read : Option String → String → m String)
    (warn : String → m Unit) (initial := "")
    (message := some "email (this will be public): ")
    (validate := validateEmail) : m String :=
  readValidated validate (read message) warn initial

private def visible (cfg : Layers) (message prior : String) : Run String := do
  let hint := if prior.isEmpty then "" else "(" ++ redact prior ++ ") "
  prompt cfg (message ++ hint)

def askUser (cfg : Layers) (username : String) : Run String :=
  readValidated Registry.Login.username (visible cfg "Username: ") (fun s => log (warnText cfg s)) username

def askEmail (cfg : Layers) (initial := "") : Run String :=
  email (fun msg => visible cfg (msg.getD "")) (fun s => log (warnText cfg s)) initial

def password (cfg : Layers) (message := "npm password: ") (prior := "") : Run String := do
  let message := message.trimAscii.toString ++ " "
  let hint := if prior.isEmpty then "" else "(<default hidden>) "
  repeat
    let answer ← prompt cfg (message ++ hint) true
    let text := if answer.isEmpty then prior else answer
    if !text.isEmpty then return text
  throw (commandError cfg "" "Password required")

end Vnpm.Runtime.UserInput
