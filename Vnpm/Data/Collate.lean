namespace Vnpm.Collate

/-- English order of printable ASCII punctuation in Node's localeCompare. -/
def punctuation := " _-,;:!?.'\"()[]{}@*/\\&#%`^+<=>|~$"

def weight (c : Char) : Char :=
  if c == '\n' then Char.ofNat 0 -- line breaks in complete yarn.lock entries
  else if c.isAlphanum then c.toLower
  else if c.toNat < 128 then Char.ofNat (punctuation.toList.idxOf c + 1)
  else c

structure Key where
  primary : String
  upper : String
  deriving Repr, BEq

def key (s : String) : Key :=
  ⟨String.ofList (s.toList.map weight), String.ofList (s.toList.map fun c =>
    if c.isUpper then '1' else '0')⟩

def le (a b : Key) : Bool :=
  if a.primary == b.primary then a.upper <= b.upper else a.primary <= b.primary

def sortBy {α : Type} (items : List α) (name : α → String) : List α :=
  (((items.map fun item => (key (name item), item)).mergeSort fun a b => le a.1 b.1)).map Prod.snd

end Vnpm.Collate
