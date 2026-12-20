import Lean.Data.Json
import Vnpm.CLI.Qr

namespace Tests.Qr

open Vnpm Qr

def probe (s : String) : Lean.Json := Id.run do
  let input := bytes s
  let some q := select input.length
    | match make s with
      | .error msg => return .str msg
      | .ok _ => return .null
  let data := codewords q input
  let symbol := encode q data
  let rows := (List.range symbol.side).map fun i =>
    String.ofList ((List.range symbol.side).map fun j =>
      if symbol.grid[i * symbol.side + j]! == 1 then '1' else '0')
  return Lean.Json.arr #[Lean.toJson q.version, Lean.toJson symbol.mask,Lean.toJson (data.map UInt8.toNat),
    Lean.toJson rows,if q.version ≤ 6 || q.version == 40 then .str (CLI.Qr.render symbol) else .null]

def run : IO Unit := do
  unless bytes "aé🚀" == [97,233,61,128] do throw (IO.userError "qr code unit encoding")
  for q in specs do
    let grid := template q
    let route := path q grid
    let sorted := (route.qsort (· < ·)).toList
    unless grid.size == q.side * q.side && route.size == q.slots &&
        (grid.data.filter (· == 2)).size == q.slots &&
        (sorted.zip sorted.tail).all (fun p => p.1 < p.2) do
      throw (IO.userError s!"QR layout {q.version}")
    let limit := q.capacity - q.overhead
    unless select limit == some q && select (limit+1) != some q &&
        ((List.range q.blocks).map q.portion).sum == q.capacity do
      throw (IO.userError "QR block sizing")
  let .ok code := make "otpauth://totp/test?secret=FIXTURE" | throw (IO.userError "QR encode")
  unless code.side == 29 && code.mask < 8 && code.grid.data.all (· < 2) &&
      (CLI.Qr.rows code).length == 31 do throw (IO.userError "QR matrix or terminal border")
  let .error msg := make (String.ofList (List.replicate 2954 'a')) | throw (IO.userError "QR overflow")
  unless msg == "code length overflow. (23652>23648)" do throw (IO.userError msg)
  IO.println "QR versions 1 to 40, distinct data positions, low bytes and overflow passed."

end Tests.Qr
