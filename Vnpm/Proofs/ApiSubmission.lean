import Vnpm.Api.Submission
import Vnpm.Proofs.ApiTransport
import Vnpm.Proofs.Publish
import Vnpm.Proofs.Publication

namespace Vnpm.Api.Submission

open Package Registry Vnpm.Archive.Publication

theorem required {names : List Json} (ok : algorithms names = .ok ()) :
    "sha512" ∈ names.filterMap Json.string? := by
  cases h : recognized names with
  | error => simp [algorithms,h,bind,Except.bind] at ok
  | ok u =>
    cases u
    simp only [algorithms,h,bind,Except.bind] at ok
    split at ok
    · contradiction
    · rename_i included
      simpa using included

theorem prepared {pkg : Json} {opts : Publish.Options} {r : Publish.Release}
    (ok : describe pkg opts = .ok r) :
    Publish.prepare ⟨"/","/"⟩ pkg opts = .ok r := by
  unfold describe at ok
  cases h : Publish.prepare ⟨"/","/"⟩ pkg opts with
  | error e =>
    simp only [h] at ok
    repeat' first | contradiction | split at ok
  | ok v =>
    simp [h,pure,Except.pure] at ok
    rw [ok]

theorem cleaned {pkg : Json} {opts : Publish.Options} {r : Publish.Release}
    (ok : describe pkg opts = .ok r) (bytes : Publish.Payload) (url : String) :
    Update.truthy (pkg.get "private") = false ∧
    (Publish.manifest r bytes url).get? "packageExtensions" = none ∧
    (Publish.manifest r bytes url).get? "patchedDependencies" = none ∧
    SemVer.clean (pkg.text "version") = some r.version ∧
    (opts.access = .str "restricted" → r.spec.request.scope? ≠ none) := by
  have good := prepared ok
  obtain ⟨pub,ext⟩ := Publish.no_extensions good bytes url
  exact ⟨pub,ext,Publish.no_patches good bytes url,(Publish.prepared good).1,
    (Publish.prepared good).2.2.2.2⟩

theorem routed {r : Publish.Release} {opts : Publish.Options} {hints : Json} {p : Plan}
    (ok : route r opts hints = .ok p) :
    p.release = r ∧ p.options.stage = opts.stage ∧ p.options.access = opts.access ∧
    Transport.pick (hints.set "spec" (.str r.name)) = .ok p.options.registry ∧
    Submit.under p.base p.target = true := by
  simp only [route,bound_success,pure,Except.pure,Except.ok.injEq] at ok
  obtain ⟨registry,pick,⟨base,dest⟩,endpoint,rfl⟩ := ok
  exact ⟨rfl,rfl,rfl,pick,(Transport.confined _ _ _ _ endpoint).1⟩

theorem authorized {fields hints : Json.Fields} {node : String} {npm access tag : Json}
    {names : List Json} {stage dry : Bool} {p : Plan}
    (ok : plan (.arr [.obj fields,.str node,npm,access,tag,.arr names,.bool stage,.bool dry,
      .obj hints]) = .ok p) :
    dry = false ∧ "sha512" ∈ names.filterMap Json.string? ∧ Submit.under p.base p.target = true ∧
    p.options.stage = stage ∧ p.options.access = access ∧
    SemVer.clean ((input (.obj fields) node npm).text "version") = some p.release.version ∧
    (access = .str "restricted" → p.release.spec.request.scope? ≠ none) := by
  simp only [plan,bound_success] at ok
  obtain ⟨r,good,⟨⟩,alg,next⟩ := ok
  cases dry
  · simp only [Bool.false_eq_true,ite_false] at next
    obtain ⟨rel,st,acc,_,under⟩ := routed next
    rw [rel]
    exact ⟨rfl,required alg,under,st,acc,(Publish.prepared (prepared good)).1,
      (Publish.prepared (prepared good)).2.2.2.2⟩
  · contradiction

theorem stage_route (p : Plan) :
    (p.method = .post ∧ path p.options.stage p.release =
      "/-/stage/package/" ++ p.release.spec.request.escapedName?.getD "undefined" ∧ p.options.stage = true) ∨
    (p.method = .put ∧ path p.options.stage p.release =
      "/" ++ p.release.spec.request.escapedName?.getD "undefined" ∧ p.options.stage = false) := by
  cases st : p.options.stage <;> simp [st,Plan.method,path,Publish.requestPath]

theorem exact_body {p : Plan} {data sha1 sha512 : ByteArray}
    {entries : List Vnpm.Archive.Entry} {packet : Wire.Packet}
    (ok : compose p data sha1 sha512 entries = .ok packet) :
    packet.metadata = p.json ∧ (manifests entries).length = 1 ∧
    (∃ pkg, raw entries = .ok pkg ∧ Update.truthy (pkg.get "private") = false ∧
      pkg.get? "packageExtensions" = none) ∧
    ∃ url, Publish.tarballURL p.options.registry p.release = .ok url ∧
      packet.body = (Publish.metadata p.release p.options.access (payload data sha1 sha512) url).render.toUTF8 := by
  unfold compose at ok
  split at ok
  · contradiction
  · rename_i doc eq
    cases ok
    obtain ⟨count,_,content⟩ := accepted eq
    refine ⟨rfl,count,public_only eq,?_⟩
    unfold Publish.body at content
    cases h : Publish.tarballURL p.options.registry p.release with
    | error => simp [h,bind,Except.bind] at content
    | ok url =>
      simp [h,bind,Except.bind,pure,Except.pure] at content
      exact ⟨url,rfl,by simp [content]⟩

theorem ambiguous_blocked (p : Plan) (data sha1 sha512 : ByteArray)
    {entries : List Vnpm.Archive.Entry} (count : (manifests entries).length ≠ 1) :
    compose p data sha1 sha512 entries = .error (problem ambiguous) := by
  simp [compose,ambiguous_rejected count]

theorem measured (p : Plan) (data sha1 sha512 : ByteArray) (url : String) :
    let bytes := payload data sha1 sha512
    let doc := Publish.metadata p.release p.options.access bytes url
    let dist := Publish.dist (p.release.manifest.get "dist") bytes url
    doc.get? "_attachments" = some (.obj [(p.release.filename,Publish.attachment data)]) ∧
    (Publish.attachment data).get? "data" = some (.str (Binary.base64 data)) ∧
    (Publish.attachment data).get? "length" = some (.num data.size) ∧
    (Publish.manifest p.release bytes url).get? "dist" = some dist ∧
    dist.get? "integrity" = some (.str ("sha512-" ++ Binary.base64 sha512)) ∧
    dist.get? "shasum" = some (.str (Binary.hex sha1)) ∧ dist.get? "tarball" = some (.str url) :=
  ⟨(Publish.bytes_attached p.release p.options.access (payload data sha1 sha512) url).1,
    (Publish.attachment_content data).1,(Publish.attachment_content data).2,
    (Publish.package_id ..).2, Publish.hashes ..⟩

theorem bound {limit size : Nat} (ok : fits limit size = true) : 4 * size ≤ 3 * limit := by
  simp [fits] at ok
  omega

end Vnpm.Api.Submission
