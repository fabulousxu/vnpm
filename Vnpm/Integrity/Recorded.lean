import Vnpm.Integrity.Check

namespace Vnpm.Integrity

/-- Comparing two sets of recorded digests uses their strongest common
    algorithm. Verification of bytes uses the full expected set instead. -/
def equivalent (old new : List Hash) : Bool :=
  let shared := new.filter fun h => old.any (·.alg == h.alg)
  old.any (matchesDigest shared)

def distinctAlgorithms (old new : List Hash) :=
  new.filter fun h => !old.any (·.alg == h.alg)

def compatible (old new : List Hash) : Except Error Unit := do
  if let some first := old.find? (fun h => new.any (·.alg == h.alg)) then
    if !equivalent old new then
      throw ⟨"EINTEGRITY", "Integrity checksum failed when using " ++ first.alg.label ++
        ": wanted " ++ render old ++ " but got " ++ render new ++ "."⟩
    for alg in (old.map (·.alg)).eraseDups do
      let additional := new.filter (·.alg == alg)
      if !additional.isEmpty && !equivalent old additional then
        throw ⟨"", "hashes do not match, cannot update integrity"⟩

/-- A manifest may supply digests for additional algorithms, but must
    not replace a digest already supplied by a lockfile. -/
def combine (old new : List Hash) : Except Error (List Hash) :=
  match compatible old new with
  | .error e => .error e
  | .ok () => .ok (old ++ distinctAlgorithms old new)

end Vnpm.Integrity
