import Vnpm.Registry.WebMfa
import Vnpm.Proofs.Mfa

namespace Vnpm.Registry.WebMfa

open Config Address Http

theorem origin {cfg : Layers} {source dest : URL} (h : contained cfg source dest = true) :
    source.scheme = dest.scheme ∧ source.host = dest.host ∧ Mfa.trusted cfg source = true := by
  simp only [contained,sameOrigin,Bool.and_eq_true,beq_iff_eq] at h
  exact ⟨h.1.1.1,h.1.1.2,h.1.2⟩

theorem every_scope {cfg : Layers} {source dest : URL} (h : contained cfg source dest = true)
    {scope : URL} (trusted : scope ∈ Mfa.roots cfg) (hit : Submit.under scope source = true) :
    Submit.under scope dest = true := by
  have all := List.all_eq_true.mp (Bool.and_eq_true_iff.mp h).2 scope trusted
  simpa [hit] using all

theorem trusted_poll {cfg : Layers} {source dest : URL} (h : contained cfg source dest = true) :
    Mfa.trusted cfg dest = true := by
  obtain ⟨root,member,hit⟩ := List.any_eq_true.mp (origin h).2.2
  exact List.any_eq_true.mpr ⟨root,member,every_scope h member hit⟩

theorem bound {cfg : Layers} {r : Response} {d : WebAuth.Dialog} (ok : dialog cfg r = some d) :
    r.status = 401 ∧
    ∃ body target page, r.json = some body ∧ Address.parse r.url = some target ∧
      Address.parse d.login = some page ∧ Oidc.secure page = true ∧
      Address.parse (body.text "doneUrl") = some d.poll ∧ Oidc.secure d.poll = true ∧
      contained cfg target d.poll = true ∧ d.poll.path.contains '%' = false := by
  simp [dialog,guard,Option.bind_eq_some_iff] at ok
  obtain ⟨h,body,json,t,src,page,login,dest,poll,⟨_,hp,hd⟩,⟨valid,path,_⟩,rfl⟩ := ok
  exact ⟨Mfa.unauthorized h,body,t,page,json,src,login,hp,poll,hd,valid,by simpa using path⟩

theorem requires_challenge (cfg : Layers) (r : Response) (absent : Mfa.challenge r = false) :
    dialog cfg r = none := by
  simp [dialog,guard,absent]

theorem no_cache (d : WebAuth.Dialog) :
    (WebAuth.pollRequest d).cache = false ∧ (WebAuth.pollRequest d).url = d.poll.format ∧
    (WebAuth.pollRequest d).headers = [] := by
  exact ⟨rfl,rfl,rfl⟩

end Vnpm.Registry.WebMfa
