import Vnpm.Config.Layers

namespace Vnpm.Package.GitRetry

/-- @npmcli/git/lib/make-error.js searches stderr, case sensitively.
    The wildcard between the two timeout fragments cannot span a JS line break. -/
def connection (message : String) : Bool :=
  ["remote error: Internal Server Error", "The remote end hung up unexpectedly",
   "Connection timed out", "Operation timed out", "Connection reset by peer",
   "SSL_ERROR_SYSCALL", "The requested URL returned error: 503"].any (message.contains ·) ||
  (message.splitToList (fun c => ['\r', '\n', '\u2028', '\u2029'].contains c)).any fun line =>
    match line.splitOn "Failed to connect to " with
    | _ :: rest => (String.intercalate "Failed to connect to " rest).contains " Timed out"
    | [] => false

def retryable (out : IO.Process.BinOutput) : Bool :=
  out.exitCode != 0 && out.exitCode != 124 &&
    (String.fromUTF8? out.stderr).any connection

structure Options where
  retries : Decimal := 2
  factor : Decimal := 10
  minimum : Decimal := 10000
  maximum : Decimal := 60000
  deriving Repr

def read (cfg : Config.Layers) : Options :=
  let value := fun key fallback => match cfg.get key with
    | some (.number n) => n
    | _ => fallback
  ⟨value "fetch-retries" 2, value "fetch-retry-factor" 10,
    value "fetch-retry-mintimeout" 10000, value "fetch-retry-maxtimeout" 60000⟩

/-- The timeout generator iterates while the integer index is less than
    the configured count, including when the count is fractional. -/
def count (n : Decimal) := (-(Decimal.divide (-n.mantissa) n.exponent)).toNat

private def asFloat (n : Decimal) : Float :=
  let x := Float.ofScientific n.mantissa.natAbs true n.exponent
  if n.mantissa < 0 then -x else x

/-- Numeric timeout sort precedes the three-attempt limit in @npmcli/git.
    Only the two smallest timeouts can ever be consumed. For negative
    factors the odd powers come first and their timers run at the minimum. -/
def firstTwo (factor : Decimal) (n : Nat) : Nat × Nat :=
  if 0 ≤ factor.mantissa then
    if factor < 1 then (n - 1, n - 2) else (0, 1)
  else if 4 ≤ n then (1, 3)
  else if n == 3 && (-factor) < 1 then (1, 2)
  else (1, 0)

def timeout (o : Options) (i : Nat) : Nat :=
  let scaled := max (asFloat o.minimum) 1 * Float.pow (asFloat o.factor) (Float.ofNat i)
  let delay := min (asFloat o.maximum) (scaled + 0.5).floor
  if delay < 1 || delay > 2147483647 then 1 else delay.toUInt64.toNat

def schedule (o : Options) : Option (List Nat) :=
  if o.maximum < o.minimum then none else
  match count o.retries with
  | 0 => some []
  | 1 => some [timeout o 0]
  | n + 2 =>
    let (a, b) := firstTwo o.factor (n + 2)
    some [timeout o a, timeout o b]

/-- A separate finite schedule belongs to each read-only Git operation.
    Never retry a successful read, an outer process timeout or an
    unclassified error. The same operation is used on each attempt. -/
def run {m : Type → Type} [Monad m] (readOnce : m IO.Process.BinOutput)
    (pause : Nat → m Unit) : List Nat → m IO.Process.BinOutput
  | [] => readOnce
  | ms :: rest => do
    let out ← readOnce
    if retryable out then
      pause ms
      run readOnce pause rest
    else return out

end Vnpm.Package.GitRetry
