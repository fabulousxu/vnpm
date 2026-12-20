import Vnpm.Archive.Contents

namespace Vnpm.Archive.Contents

theorem flat_no_separator (c : Char) : flatten c ≠ '/' ∧ flatten c ≠ '\\' := by
  by_cases h : c = '/'
  · subst c
    decide
  by_cases k : c = '\\'
  · subst c
    decide
  simp [flatten,h,k]

theorem output_no_separator (name version : String) (c : Char)
    (mem : c ∈ (outputName name version).toList) : c ≠ '/' ∧ c ≠ '\\' := by
  simp only [outputName, String.toList_append, List.mem_append, String.toList_map, List.mem_map] at mem
  rcases mem with ⟨a, _, rfl⟩ | suffix
  · exact flat_no_separator a
  · change c ∈ ['.', 't', 'g', 'z'] at suffix
    simp at suffix
    rcases suffix with rfl | rfl | rfl | rfl <;> decide

theorem destination_single {name version : String} {p : Path}
    (ok : destination name version = .ok p) :
    p.parts = [outputName name version] ∧ safePart (outputName name version) = true := by
  unfold destination at ok
  dsimp at ok
  split at ok
  · rename_i h
    cases ok
    exact ⟨rfl,by simpa [safePath] using h⟩
  · contradiction

theorem sorted_perm (files : List File) : (sorted files).Perm files := by
  let decorate := fun f : File => (key f.path, f)
  have p := (List.mergeSort_perm (files.map decorate) (fun a b => le a.1 b.1)).map Prod.snd
  simpa [sorted, List.map_map, Function.comp_def, decorate] using p

theorem sorted_total (files : List File) : total (sorted files) = total files := by
  apply (sorted_perm files).foldl_eq'
  intro a _ b _ n
  exact Nat.add_right_comm _ _ _

variable (pkg : Json) (size : Nat) (sha1 sri : String) (hs : List Tar.Header)

theorem report_entries (f : File) :
    f ∈ (report pkg size sha1 sri hs).files ↔ ∃ h ∈ hs, file h = f := by
  exact (sorted_perm (hs.map file)).mem_iff.trans List.mem_map

theorem report_count :
    (report pkg size sha1 sri hs).files.length = (report pkg size sha1 sri hs).entryCount := by
  exact (sorted_perm (hs.map file)).length_eq.trans (List.length_map ..)

theorem report_size :
    total (report pkg size sha1 sri hs).files = (report pkg size sha1 sri hs).unpackedSize := by
  exact sorted_total (hs.map file)

theorem report_bundled (name : String) :
    name ∈ (report pkg size sha1 sri hs).bundled ↔ ∃ h ∈ hs, bundle? h.name = some name := by
  simp [report]

end Vnpm.Archive.Contents
