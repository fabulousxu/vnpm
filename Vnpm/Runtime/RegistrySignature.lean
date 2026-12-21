import Vnpm.Audit.RegistrySignature

namespace Vnpm.Runtime.RegistrySignature

open Audit.Signatures

/-- Only the cryptographic primitive and key decoding run in Node.
    Public verification material is passed through stdin. The process
    receives neither project resolution paths nor inherited options. -/
private def adapter := r#"
const fs = require('node:fs')
const crypto = require('node:crypto')
const check = ({key,message,signature}) => {
  try {
    const spki = Buffer.from(key, 'base64')
    const publicKey = crypto.createPublicKey({format:'der',type:'spki',key:spki})
    const sig = Buffer.from(signature, 'base64')
    if (!sig.length || sig.toString('base64') !== signature) return false
    return crypto.verify('sha256',Buffer.from(message, 'utf8'),publicKey,sig)
  } catch {
    return null
  }
}
const jobs = JSON.parse(fs.readFileSync(0, 'utf8'))
process.stdout.write(JSON.stringify(jobs.map(check)))
"#

def payload (j : Job) := Json.obj [("key",.str j.key.bytes),("message",.str j.message),
  ("signature",.str j.signature.value)]

def answers (count : Nat) (raw : ByteArray) : Except Error (List (Except Error Bool)) := do
  let some text := String.fromUTF8? raw | throw badReply
  let .ok (.arr values) := Json.parse text | throw badReply
  if values.length != count then throw badReply
  values.mapM fun v => match v with
    | .bool b => pure (.ok b)
    | .null => pure (.error malformedKey)
    | _ => throw badReply

def verify (node : String) (jobs : List Job) : IO (Except Error (List (Except Error Bool))) := do
  if jobs.isEmpty then return .ok []
  if node == (← IO.appPath).toString then return .error badReply
  let input := (Json.arr (jobs.map payload)).render.toUTF8
  let .ok result ← (IO.Process.binOutput {
    cmd := node, cwd := some "/", inheritEnv := false
    args := #["--no-global-search-paths","--input-type=commonjs","-e",adapter]
    env := #[("NODE_DISABLE_COMPILE_CACHE",some "1")]
  } (some input)).toBaseIO | return .error badReply
  if result.exitCode != 0 then return .error badReply
  return answers jobs.length result.stdout

def check (node : String) (m : Metadata) (ring : List Key) : IO (Except Error (Except Failure Bool)) := do
  let jobs := (plan m ring).filterMap Except.toOption
  return (← verify node jobs).bind (assess m ring)

end Vnpm.Runtime.RegistrySignature
