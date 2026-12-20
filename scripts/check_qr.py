"""Pin the byte mode, full module grid and terminal rendering used by profile enable-2fa."""
from random import Random
from check_data import check_values


def check_qr(npm,env,binary):
    # Maximum payload for each L symbol. Exercise both neighbors of every transition.
    capacities=(17,32,53,78,106,134,154,192,230,271,321,367,425,458,520,586,644,718,792,858,
                929,1003,1091,1171,1273,1367,1465,1528,1628,1732,1840,1952,2068,2188,2303,
                2431,2563,2699,2809,2953)
    rng=Random(12)
    values=["","a","42","1"*16,"中文字符","a💡b🚀","é","😃"*9,"\x00"*55,
            "otpauth://totp/npm:fixture?secret=FIXTURE&issuer=npm",
            "".join(chr(n) for n in range(256))]
    for limit in capacities:
        values.extend("".join(chr(rng.randrange(256)) for _ in range(limit+d)) for d in (-1,0,1))
    values.extend("otpauth://totp/example:acct?issuer=example&secret=" +
                  "".join(rng.choices("ABCDEFGHJKLMNPQRSTUVWXYZ234567",k=n)) for n in range(1,97))
    values.append("x"*4096)
    check_values(npm,env,binary,"qr",values,r"""
      const assert = require("node:assert/strict")
      // The JS polynomial shifts append uninitialized cells. Preserve every raw
      // divergence as a separate assertion before comparing the unsigned bytes
      // consumed by mapData (data[byteIndex] >>> bitIndex).
      const sparse = new Map([[1004,1359],[2067,2610],[2700,3526],[2809,3513]])
      const QR = require("qrcode-terminal/vendor/QRCode")
      const term = require("qrcode-terminal")
      const output = inputs.map(s => {
        const q = new QR(-1,term.error)
        q.addData(s)
        let mask
        const impl = q.makeImpl
        q.makeImpl = (test,i) => {
          if (!test) mask = i
          return impl.call(q,test,i)
        }
        try { q.make() } catch (e) {
          if (!/^code length overflow\./.test(e.message)) throw e
          return e.message
        }
        let text = null
        if (q.typeNumber <= 6 || q.typeNumber === 40) term.generate(s,x => {text=x})
        const words = Array.from(q.dataCache, x => x >>> 0)
        const raw = words.slice()
        if (sparse.has(s.length)) {
          const index = sparse.get(s.length)
          assert.equal(q.dataCache[index],undefined)
          assert.equal(words[index],0)
          raw[index] = undefined
          sparse.delete(s.length)
        }
        assert.deepEqual(q.dataCache,raw)
        return [q.typeNumber,mask,words,q.modules.map(row => row.map(Number).join("")),text]
      })
      assert.equal(sparse.size,0)
      console.log(JSON.stringify(output))
    """,deny_tcp=True)
