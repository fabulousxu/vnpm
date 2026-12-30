import Vnpm.Api.ArbIdealFetch
import Vnpm.Proofs.ApiPackInput
import Vnpm.Proofs.ApiPackGitNetwork

namespace Vnpm.Api.ArbIdealFetch

open Package Registry.SourcePolicy Vnpm.Archive

theorem routed (ctx : Spec.Context) (s : Spec.Result) (policy : Json) (root : Bool)
    (out : Json) (ok : route ctx s policy root = .ok out) :
    allowed (Pack.lookup policy (kind s)) root = true ∧
    PackInput.replay ctx s = true ∧ out = PackInput.describe s true false := by
  unfold route at ok
  obtain ⟨_,auth,step⟩ := (bound_success ..).mp ok
  simp only [Pack.permission,Bool.false_or] at auth
  split at auth
  · rename_i yes
    split at step
    · contradiction
    · rename_i replay
      cases step
      exact ⟨yes,by simpa using replay,rfl⟩
  · contradiction

theorem prepared (i : PackInput.Input) (policy : Json) (root : Bool) (out : Json)
    (ok : prepare i policy root = .ok out) :
    ∃ s, PackInput.parse i = .ok s ∧
      allowed (Pack.lookup policy (kind s)) root = true ∧
      PackInput.replay (PackInput.context i) s = true ∧
      out = .arr [.str (kind s),.str s.request.raw,Pack.describe s true false] ∧
      (Pack.describe s true false).get "write" = .bool false ∧
      (Pack.describe s true false).get "hooks" ≠ .bool true := by
  obtain ⟨s,read,step⟩ := (bound_success ..).mp ok
  obtain ⟨yes,checked,eq⟩ := routed _ _ _ _ _ step
  exact ⟨s,read,yes,checked,eq,rfl,by simp [Pack.hook_scope]⟩

theorem denied (ctx : Spec.Context) (s : Spec.Result) (policy : Json) (root : Bool)
    (blocked : Pack.lookup policy (kind s) = "none" ∨
      Pack.lookup policy (kind s) = "root" ∧ root = false) (out : Json) :
    route ctx s policy root ≠ .ok out := by
  intro ok
  have auth := (routed _ _ _ _ _ ok).1
  rcases blocked with stop | ⟨stop,rfl⟩ <;> simp [allowed,stop] at auth

theorem local_git (j : PackGitStore.Job) (id : GitSource.Id) (addr : String)
    (pkg : Json) (raw : String) (out : Wire.Packet)
    (ok : git (PackGitStore.confirm j id addr) pkg raw = .ok out) :
    out = packet pkg raw (.str addr) ∧ ∃ spec g, Spec.parse ⟨"/",j.source.home⟩ addr = .ok spec ∧
    spec.source = .git g ∧ GitSource.localRepo (GitHosted.transport g) = some j.dir ∧
    GitSource.folder g.attrs = some j.source.subdir ∧ g.attrs.commit = some id.text ∧
    g.attrs.range = none := by
  obtain ⟨resolved,read,step⟩ := (bound_success ..).mp ok
  obtain ⟨rfl,spec⟩ := PackGitStore.confirmed _ _ _ _ read
  cases step
  exact ⟨rfl,spec⟩

theorem remote_git (j : PackGitNetwork.Job) (id : GitSource.Id) (addr : String)
    (pkg : Json) (raw : String) (out : Wire.Packet)
    (ok : git (PackGitNetwork.confirm j id addr) pkg raw = .ok out) :
    out = packet pkg raw (.str addr) ∧ ∃ spec g u, Spec.parse ⟨"/",j.source.home⟩ addr = .ok spec ∧
    spec.source = .git g ∧ GitRemote.repositoryRoute false (GitHosted.transport g) = .ok (.fetch u) ∧
    u.url = j.endpoint.url ∧ GitSource.folder g.attrs = some j.source.subdir ∧
    g.attrs.commit = some id.text ∧ g.attrs.range = none := by
  obtain ⟨resolved,read,step⟩ := (bound_success ..).mp ok
  obtain ⟨rfl,spec⟩ := PackGitNetwork.confirmed _ _ _ _ read
  cases step
  exact ⟨rfl,spec⟩

theorem package_contents (entries : Array Entry) (out : Json × String)
    (ok : readPackage entries = .ok out) :
    ∃ file raw pkg bins, (entries.filter isManifest).back? = some file ∧
    String.fromUTF8? file.bytes = some raw ∧ Json.parseFile raw = .ok pkg ∧
    GitBins.discover pkg (entries.map (·.path.text)) = .ok bins ∧
    out = (Normalize.withBins pkg bins,raw) := by
  rw [Array.back?_filter]
  unfold readPackage at ok
  split at ok
  · rename_i file found
    split at ok
    · rename_i raw valid
      cases read : Json.parseFile raw with
      | error e => simp [read,bind,Except.bind] at ok
      | ok pkg =>
        cases bins : GitBins.discover pkg (entries.map (·.path.text)) with
        | error e => simp [read,bins,bind,Except.bind] at ok
        | ok values =>
          simp [read,bins,bind,Except.bind,pure,Except.pure] at ok
          exact ⟨file,raw,pkg,values,found,valid,read,bins,ok.symm⟩
    · contradiction
  · contradiction

theorem archive_manifest (entries : Array Entry) (out : Wire.Packet)
    (ok : unpack entries = .ok out) :
    ∃ file raw pkg bins, (entries.filter isManifest).back? = some file ∧
    String.fromUTF8? file.bytes = some raw ∧ Json.parseFile raw = .ok pkg ∧
    GitBins.discover pkg (entries.map (·.path.text)) = .ok bins ∧
    out = packet (Normalize.withBins pkg bins) raw := by
  cases read : readPackage entries with
  | error e => simp [unpack,read,bind,Except.bind] at ok
  | ok pair =>
    obtain ⟨file,raw,pkg,bins,last,bytes,doc,found,rfl⟩ := package_contents _ _ read
    simp [unpack,read,bind,Except.bind,pure,Except.pure] at ok
    exact ⟨file,raw,pkg,bins,last,bytes,doc,found,ok.symm⟩

theorem invalid_archive (message : String) : archive (.error message) =
    .error {code := "TAR_BAD_ARCHIVE",message} := by rfl

end Vnpm.Api.ArbIdealFetch
