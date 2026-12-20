namespace Vnpm.Uri

private def hex? (byte : UInt8) : Option Nat :=
  let n := byte.toNat
  if 48 ≤ n && n ≤ 57 then some (n - 48)
  else if 65 ≤ n && n ≤ 70 then some (n - 55)
  else if 97 ≤ n && n ≤ 102 then some (n - 87)
  else none

private def unescape : List UInt8 → ByteArray → Option ByteArray
  | [], out => some out
  | 37 :: a :: b :: rest, out => do
    let x ← hex? a
    let y ← hex? b
    unescape rest (out.push (16 * x + y).toUInt8)
  | 37 :: _, _ => none
  | x :: xs, out => unescape xs (out.push x)

def decode (s : String) : Option String := do
  if !s.contains '%' then return s
  String.fromUTF8? (← unescape s.toUTF8.data.toList {})

private def digit (n : Nat) : Char := Char.ofNat (if n < 10 then 48 + n else 55 + n)

def escape (s : String) (reserved : String) : String :=
  s.toUTF8.data.foldl (fun out b =>
    let n := b.toNat
    let c := Char.ofNat n
    if n < 33 || n > 126 || reserved.contains c then
      ((out.push '%').push (digit (n / 16))).push (digit (n % 16))
    else out.push c) ""

private def dotPart (encoded : Bool) (part : String) : String :=
  if encoded then (part.replace "%2e" ".").replace "%2E" "." else part

/-- Normalize a URL path without collapsing consecutive slashes. Path
    literals in file specs escape the percent sign before URL parsing. -/
def normalizePath (path : String) (encoded := false) : String :=
  let parts := (path.dropPrefix "/").toString.splitOn "/"
  let stack := parts.foldl (fun acc piece =>
    match dotPart encoded piece with
    | "." => acc
    | ".." => acc.tail
    | _ => piece :: acc) []
  let last := dotPart encoded (parts.getLast?.getD "")
  let trail := if !stack.isEmpty && [".", ".."].contains last then "/" else ""
  "/" ++ String.intercalate "/" stack.reverse ++ trail

end Vnpm.Uri
