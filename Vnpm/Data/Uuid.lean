namespace Vnpm.Uuid

def hex (c : Char) : Bool := c.isDigit || ('a' ≤ c && c ≤ 'f') || ('A' ≤ c && c ≤ 'F')

/-- npm validates the entire UUID spelling without requiring a specific
    version or variant. No punctuation except the four hyphens is accepted. -/
def valid (s : String) : Bool :=
  (s.splitOn "-").map String.length == [8,4,4,4,12] &&
    s.toList.all fun c => c == '-' || hex c

end Vnpm.Uuid
