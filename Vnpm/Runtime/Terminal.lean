import Vnpm.Runtime.Script
import Vnpm.CLI.Display

namespace Vnpm.Runtime.Terminal

@[extern "vnpm_term_acquire"]
private opaque acquire : IO UInt32

@[extern "vnpm_term_release"]
private opaque release : IO UInt32

@[extern "vnpm_term_read"]
private opaque read (timeout : UInt32) : IO UInt32

inductive Answer where
  | line (value : String)
  | eof
  | cancel
  | done

def interactive : IO Bool := do
  return (← (← IO.getStdin).isTty) && (← (← IO.getStdout).isTty)

def render (msg : String) : String :=
  let col := ((msg.splitOn "\n").getLast?.getD "").length + 1
  "\x1b[1G\x1b[0J" ++ msg ++ "\x1b[" ++ toString col ++ "G"

def echo (hidden : Bool) (content : ByteArray) : ByteArray :=
  if hidden then {} else content

private def write (hidden : Bool) (bytes : ByteArray) : IO Unit := do
  let text := echo hidden bytes
  if !text.isEmpty then
    let out ← IO.getStdout
    out.write text
    out.flush

private def decode (bytes : ByteArray) : IO String := do
  let some line := String.fromUTF8? bytes | throw (IO.userError "Invalid terminal input")
  return line

private def edit (message : String) (hidden display : Bool) (stop : IO Bool) : IO Answer := do
  Script.standard (if display then render message else message)
  let mut data : ByteArray := {}
  repeat
    if ← stop then
      if display && !hidden then Script.standard "\r\n"
      return .done
    let n ← read 40
    if n == 257 then continue
    if n == 258 then throw (IO.userError "Cannot read terminal")
    if n == 256 || n == 4 then return .eof
    if n == 3 then return .cancel
    if n == 10 || n == 13 then
      if display && !hidden then Script.standard "\r\n"
      return .line (← decode data)
    if n == 127 || n == 8 || n == 21 then
      if data.isEmpty then continue
      let text ← decode data
      let s := if n == 21 then "" else (text.dropEnd 1).toString
      data := s.toUTF8
      if display then write hidden (render (message ++ s)).toUTF8
    else if n >= 32 then
      let b := n.toUInt8
      data := data.push b
      if display then write hidden (ByteArray.mk #[b])
    else
      -- Never silently remove a control character from a secret.
      return .cancel
  return .eof

/-- Disable kernel echo before exposing the prompt, including when stdout
    is redirected. Always restore the saved attributes on completion or error. -/
def input (msg : String) (hidden := false) (stop : IO Bool := pure false) : IO Answer := do
  let message := CLI.Display.format msg
  let src ← IO.getStdin
  if !(← src.isTty) then
    Script.standard message
    let raw ← src.getLine
    if raw.isEmpty then return .eof
    return .line ((raw.dropSuffix "\n").dropSuffix "\r").toString
  unless (← acquire) == 1 do throw (IO.userError "Cannot secure terminal input")
  try edit message hidden (← (← IO.getStdout).isTty) stop
  finally
    unless (← release) == 1 do throw (IO.userError "Cannot restore terminal settings")

end Vnpm.Runtime.Terminal
