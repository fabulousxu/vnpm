import Vnpm.Archive.Writer

namespace Vnpm.Archive.Writer

theorem round_trip (files : Array Entry) (bound : Nat) (data : ByteArray)
    (ok : write files bound = .ok data) :
    data.size ≤ bound ∧ ∃ actual, Tar.read data = .ok actual ∧ contents actual = contents files := by
  unfold write at ok
  split at ok
  · contradiction
  split at ok
  · contradiction
  split at ok
  · rename_i _ _ actual decoded cert
    cases ok
    exact ⟨cert.1, actual, decoded, cert.2⟩
  · contradiction

theorem exact_contents (files : Array Entry) (bound : Nat) (data : ByteArray)
    (ok : write files bound = .ok data) (actual : Array Entry)
    (read : Tar.read data = .ok actual) :
    actual.map (·.bytes) = files.map (·.bytes) := by
  obtain ⟨_, decoded, same, matchesFiles⟩ := round_trip files bound data ok
  rw [read] at same
  cases same
  have equality := congrArg (Array.map (fun c : Contents => c.2.2.1)) matchesFiles
  simpa [contents, Array.map_map, Function.comp_def] using equality

end Vnpm.Archive.Writer
