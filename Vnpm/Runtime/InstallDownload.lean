import Vnpm.Install.RegistrySource
import Vnpm.Runtime.SaveInstall

namespace Vnpm.Runtime.InstallDownload

open Config Graph CLI Package Registry Install HttpClient

abbrev Run := ExceptT HttpClient.PackageError IO

def fail (cfg : Layers) (code msg : String) : Run α :=
  throw {code, message := msg, result := commandError cfg code msg}

def effective (cfg : Layers) (raw : String) : Option Address.URL := do
  let u ← Address.parse raw
  let base ← Address.parse (cfg.string "registry")
  return RegistrySource.replace u base (cfg.string "replace-registry-host" "npmjs")

def check (s : Reify.Scheduled) (n : Node) (spec : Spec.Result) (direct : Bool) : Run Spec.Result := do
  let cfg := s.ctx.cfg
  let mut spec := spec
  let mut blocked := SourcePolicy.check cfg spec direct
  if let .remote raw := spec.source then
    let some u := effective cfg raw | fail cfg "ERR_INVALID_URL" "Invalid URL"
    let ctx : Spec.Context := ⟨s.tree.opts.root,s.tree.opts.home⟩
    let .ok next := Spec.resolve ctx n.name u.format | fail cfg "ERR_INVALID_URL" "Invalid URL"
    unless next.type == "remote" do fail cfg "ERR_INVALID_URL" "Invalid URL"
    spec := next
    let pick := fun name => HttpClient.registry cfg (Name.scope? name)
    let approved := RegistrySource.authorized s.tree n pick u
    blocked := RegistrySource.denial cfg u next approved direct
  if let some d := blocked then
    throw {code := d.code, message := d.summary, result := RegistryError.describe cfg d.code d.summary d.detail}
  return spec

/-- The effective URL was already rewritten and checked by Arborist. A
    digest remembered from a no-store response stays local to the client. -/
def remote (s : Reify.Scheduled) (n : Node) (spec : Spec.Result) (url : String)
    (claim : Option String) (initialMiss := false) : Run Vnpm.Archive.Tarball := do
  -- Isolated nodes lack a public integrity field. Carry the logical
  -- digest in the local check, without sending an extra HTTP header.
  let linked := !s.ctx.cfg.isGlobal && s.ctx.cfg.string "install-strategy" == "linked"
  let name := if linked && !n.packageName.isEmpty then n.packageName else n.name
  let complete := s.ctx.dry || s.ctx.cfg.flag "package-lock-only"
  let label := "remote:" ++ (if complete then "" else name ++ "@") ++ url
  let target : Download.Target := {
    url, origin := spec.format, packageId := spec.format, label,
    expected := if linked || n.integrity.isEmpty then none else some n.integrity, cacheTarball := false}
  ExceptT.mk (s.ctx.session.client.download target claim (initialMiss := initialMiss))

abbrev Selected := Except HttpClient.PackageError HttpClient.Packument

/-- An old lock can already have required a compact packument. Reuse
    only the document selected by the same registry and Accept mode.
    Selection, release policy, and the independent archive check still
    run for the exact version being downloaded. -/
def previous (cfg : Layers) (req : Spec.Request) (journal : Manifests.Journal) : Option (String × Json) := do
  let key := Manifests.documentKey cfg req (ReleasePolicy.cutoff cfg 0).isSome
  return (key, ← journal.documents[key]?)

def cached (session : Manifests.Session) (req : Spec.Request) : IO (Option Selected) := do
  let client := session.client
  let some (key,doc) := previous client.cfg req (← session.journal.get) | return none
  if let some emit := client.report then emit (FetchLog.lookup key true)
  session.journal.modify (·.touch key)
  return some (← client.selectResponse req (← DiskCache.clock) (.ok ⟨doc,""⟩))

/-- A lock can omit registry tarball addresses. Recover the manifest for the
    exact version while retaining any checksum provided by the lock. -/
def byVersion (s : Reify.Scheduled) (spec : Spec.Result) (claim : Option String)
    (selected : Option Selected := none) :
    Run Vnpm.Archive.Tarball := do
  let client := s.ctx.session.client
  let cfg := client.cfg
  let some (req, .version _) := spec.registryTarget? |
    fail cfg "EINVALIDTREE" "Missing exact version for registry download"
  let packet ← match selected with
    | some result => ExceptT.mk (pure result)
    | none => do
      if let some result ← cached s.ctx.session req then ExceptT.mk (pure result)
      else ExceptT.mk (client.manifest req)
  let target ← match Download.registry cfg req packet.data with
    | .error e => fail cfg e.code e.message
    | .ok target => pure target
  let old := Integrity.parse (claim.getD "")
  let new := Integrity.parse (target.expected.getD "")
  let combined ← match Integrity.combine old new with
    | .error e => fail cfg e.code e.message
    | .ok rows => pure rows
  let expected := if combined.isEmpty then none else some (Integrity.render combined)
  let independent := claim.toList ++ target.expected.toList
  let tar ← ExceptT.mk (client.download {target with expected} none independent)
  return {tar with notice := packet.notice ++ tar.notice}

end Vnpm.Runtime.InstallDownload
