import Vnpm.Api.Protocol

namespace Vnpm.Api.ArbSignals

def common := ["SIGABRT","SIGALRM","SIGHUP","SIGINT","SIGTERM"]
def posix := ["SIGVTALRM","SIGXCPU","SIGXFSZ","SIGUSR2","SIGTRAP","SIGSYS","SIGQUIT","SIGIOT"]
def linux := ["SIGIO","SIGPOLL","SIGPWR","SIGSTKFLT","SIGUNUSED"]

def names (platform : String) : List String :=
  if platform == "win32" then common
  else common ++ posix ++ (if platform == "linux" then linux else [])

def reserve (count maximum : Nat) : Option Nat :=
  if maximum ≤ count then some (count + 1) else none

def relay (remaining : Nat) : Bool := remaining == 0

def plan : Json → Result
  | .str platform => .ok (.arr ((names platform).map Json.str))
  | .null => .ok (.arr [.str "beforeExit",.num 500])
  | .arr [.str "relay",.num ⟨.ofNat n,0⟩] => .ok (.bool (relay n))
  | .arr [.str "limit",.num ⟨.ofNat n,0⟩,.num ⟨.ofNat m,0⟩] =>
    if n < 9007199254740991 ∧ m ≤ 9007199254740991 then
      .ok ((reserve n m).map Json.num |>.getD .null)
    else .error invalid
  | _ => .error invalid

end Vnpm.Api.ArbSignals
