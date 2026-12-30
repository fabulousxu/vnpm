import Vnpm.Api.Protocol
import Vnpm.Package.GitRetry

namespace Vnpm.Api.PackGitRetry

open Package.GitRetry

/-- Direct package library callers supply either a retry object, an
    ordered list of delays or top-level fetch settings. No CLI config
    is loaded on this path. -/
structure Plan where
  delays : List Nat
  limit : Option Nat := none
  deriving BEq, Repr

def timeLimit (value : Json) : Option Nat :=
  match value with
  | .num n => if n.mantissa == 0 then none else some (count n)
  | _ => none

def waitMs : Json → Nat
  | .num n =>
    if n < 1 || (2147483647 : Decimal) < n then 1 else
      (Decimal.divide n.mantissa n.exponent).toNat
  | _ => 1

def numeric (values : Json) (key : String) (fallback : Decimal) (ignoreZero := false) : Decimal :=
  match values.get key with
  | .num n => if ignoreZero && n.mantissa == 0 then fallback else n
  | _ => fallback

def topLevel (values : Json) : Options :=
  {retries := numeric values "fetchRetries" 2 true
   factor := numeric values "fetchRetryFactor" 10 true
   minimum := numeric values "fetchRetryMintimeout" 1000 true
   maximum := numeric values "fetchRetryMaxtimeout" 60000 true}

def settings (values : Json) : Options :=
  {retries := numeric values "retries" 10
   factor := numeric values "factor" 2
   minimum := numeric values "minTimeout" 1000
   maximum := numeric values "maxTimeout" 2147483648}

/-- @gar/promise-retry repeats its final timeout in forever mode. The
    connection error still stops the Git operation on the third attempt. -/
def generated (options : Options) (forever : Bool) (limit : Option Nat) : Except Error Plan := do
  let some delays := schedule options |
    throw {message := "minTimeout is greater than maxTimeout"}
  let waits := if forever then
      match delays with
      | [] =>
        let ms := if options.retries.mantissa == 0 then timeout options 0 else 1
        [ms, ms]
      | [first] => [first, first]
      | rest => rest
    else delays
  return ⟨waits, limit⟩

def plan (values : Json) : Except Error Plan :=
  match values.get "retry" with
  | .arr delays => .ok ⟨(delays.take 2).map waitMs, none⟩
  | .null => generated (topLevel values) false none
  | options => generated (settings options) (options.get "forever" == .bool true)
      (timeLimit (options.get "maxRetryTime"))

def notice (args : List String) (attempt : Nat) : String :=
  "Retrying git command: " ++ String.intercalate " " args ++ " attempt # " ++ toString attempt

def attemptLimit : Nat := 3

def failure (args : List String) (status : UInt32) (stdout stderr : String) (connection : Bool) : Error :=
  let fields : Json.Fields := [("cmd", .str "/usr/bin/git"), ("args", .arr (args.map Json.str)),
    ("code", .num status.toNat), ("signal", .null), ("stdout", .str stdout), ("stderr", .str stderr)]
  {message := if connection then "A git connection error occurred" else "An unknown git error occurred"
   details := [("gitFailure", .arr [.bool connection, .obj fields, .num attemptLimit])]}

end Vnpm.Api.PackGitRetry
