import Vnpm.CLI.Display
import Vnpm.Data.Inspect

namespace Vnpm.CLI.Display

/-- Values including non-JSON arguments passed to util.formatWithOptions at the host
    boundary. Strings stay unquoted, including inspect.custom results. -/
inductive Printable where
  | value (v : Json)
  | undefined
  | nan

def Printable.text : Printable → String
  | .value (.str s) => s
  | .value v => Inspect.value (some v) false 2
  | .undefined => "undefined"
  | .nan => "NaN"

/-- A host may supply an inspection callback. It is evaluated on flush,
    and its result goes through the same cleaning as an ordinary value. -/
inductive Argument where
  | plain (v : Printable)
  | custom (inspect : Unit → Printable)

def Argument.resolve : Argument → Printable
  | .plain v => v
  | .custom inspect => inspect ()

def Argument.clean (a : Argument) := Config.redact (format a.resolve.text)

structure Buffer where
  paused : Bool := true
  items : Array Argument := #[]

def Buffer.enqueue (s : Buffer) (a : Argument) : Buffer :=
  {s with items := s.items.push a}

/-- Normal output is immediate after load. An explicit buffered message
    always waits for the next flush, even while output is enabled. -/
def Buffer.standard (s : Buffer) (a : Argument) : Buffer × List String :=
  if s.paused then (s.enqueue a, []) else (s, [a.clean])

def Buffer.flush (s : Buffer) : Buffer × List String :=
  (⟨false,#[]⟩, s.items.toList.map Argument.clean)

/-- Ordinary text output.buffer entries at the end of an embedded command. -/
def bufferedText (items : List Json) : String :=
  let pending := items.foldl (fun (s : Buffer) v => s.enqueue (.plain (.value v))) {}
  String.join (pending.flush.2.map (· ++ "\n"))

end Vnpm.CLI.Display
