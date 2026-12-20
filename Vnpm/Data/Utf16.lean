namespace Vnpm.Utf16

/-- JavaScript string length and edit distance count UTF-16 code units. -/
def units (s : String) : List Nat :=
  s.toList.flatMap fun c =>
    if c.toNat < 0x10000 then [c.toNat] else
      let n := c.toNat - 0x10000
      [0xd800 + n / 1024, 0xdc00 + n % 1024]

def length (s : String) : Nat :=
  s.toList.foldl (fun n c => n + if c.toNat < 0x10000 then 1 else 2) 0

end Vnpm.Utf16
