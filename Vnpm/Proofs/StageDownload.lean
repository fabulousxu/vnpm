import Vnpm.Archive.StageDownload
import Vnpm.Proofs.Object
import Vnpm.Proofs.Contents

namespace Vnpm.Archive.StageDownload

theorem selected {entries : List Entry} {file : Entry} (ok : select entries = .ok file) :
    candidates entries = [file] ∧ file ∈ entries ∧ file.directory = false ∧
    file.originalName = "package/package.json" := by
  have single : candidates entries = [file] := by
    unfold select at ok
    split at ok <;> try contradiction
    cases ok
    assumption
  have mem : file ∈ candidates entries := by simp [single]
  exact ⟨single,by simpa [candidates] using mem⟩

theorem ambiguous {entries : List Entry} (many : 1 < (candidates entries).length) :
    select entries = .error "Multiple package.json entries in staged tarball" := by
  unfold select
  split <;> simp_all

theorem inspected {bytes : ByteArray} {listing : Listing} (ok : inspect bytes = .ok listing) :
    Contents.headers bytes = .ok listing.headers ∧
    ∃ entries file, Tar.read bytes = .ok entries ∧ candidates entries.toList = [file] ∧
      file ∈ entries.toList ∧ file.originalName = "package/package.json" ∧ parse file = .ok listing.pkg := by
  cases entries : Tar.read bytes with
  | error e => simp [inspect,entries,Except.mapError,Bind.bind,Except.bind] at ok
  | ok files =>
    cases pick : select files.toList with
    | error e => simp [inspect,entries,Except.mapError,pick,Bind.bind,Except.bind] at ok
    | ok file =>
      cases pkg : parse file with
      | error e => simp [inspect,entries,Except.mapError,pick,pkg,Bind.bind,Except.bind] at ok
      | ok manifest =>
        cases hs : Contents.headers bytes with
        | error e => simp [inspect,entries,Except.mapError,pick,pkg,hs,Bind.bind,Except.bind] at ok
        | ok headers =>
          simp [inspect,entries,Except.mapError,pick,pkg,hs,Bind.bind,Except.bind,Pure.pure,Except.pure] at ok
          subst listing
          have found := selected pick
          exact ⟨rfl,files,file,rfl,found.1,found.2.1,found.2.2.2,pkg⟩

theorem measured (listing : Listing) (data : ByteArray) (sha1 sri : String) :
    let r := report listing data sha1 sri
    r.size = data.size ∧ r.shasum = sha1 ∧ r.integrity = sri ∧
      r.entryCount = listing.headers.length := by exact ⟨rfl,rfl,rfl,rfl⟩

theorem no_version {listing : Listing} (missingVersion : listing.pkg.get? "version" = none)
    (r : Contents.Report) :
    ((exportReport listing r).get r.name).get? "version" = none := by
  simp only [exportReport,missingVersion,Option.isNone_none,ite_true]
  have h : (Json.obj [(r.name,r.json.erase "version")]).get r.name = r.json.erase "version" := by
    simp [Json.get,Json.get?,Json.fields]
  rw [h,Json.get_erase]

theorem one_file {r : Contents.Report} {id : String} {p : Path}
    (ok : destination r id = .ok p) :
    Uuid.valid id = true ∧ p.parts = [filename r id] ∧ safePart (filename r id) = true := by
  simp only [destination] at ok
  split at ok
  · rename_i valid
    cases ok
    simp [safePath] at valid
    exact ⟨valid.1,rfl,valid.2⟩
  · contradiction

theorem no_subdirectory {r : Contents.Report} {id : String}
    (separator : (filename r id).contains '/' = true ∨ (filename r id).contains '\\' = true) :
    destination r id = .error "Refusing unsafe staged package filename" := by
  rcases separator with bad | bad <;> simp [destination,safePath,safePart,bad]

end Vnpm.Archive.StageDownload
