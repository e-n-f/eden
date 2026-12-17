#!/usr/bin/env python3
"""
Fit the polynomials of LANG.SYSTEM's math (src/system/math.s), in least
squares on relative error at Chebyshev points, and print them and the
constants as ca65 .byte lines, in the 4-byte floats of src/lang/fp.s
(exponent + $80, then a 24-bit two's complement mantissa from 1 to 2).
Each fit's largest error, with its coefficients rounded to 24 bits, goes
to stderr.  Needs numpy.

    tools/mathcoef.py
"""
import sys
import numpy as np, math
def enc(v):
    if v == 0: return [0,0,0,0]
    e = math.floor(math.log2(abs(v)))
    M = round(abs(v) / 2**e * 2**22)
    if M >= 2**23: M//=2; e+=1
    if v < 0:
        M = -M
        if M == -2**22: M = -2**23; e -= 1
        M &= 0xFFFFFF
    X = e + 0x80
    assert 0 < X < 256
    return [X, (M>>16)&255, (M>>8)&255, M&255]
def dec(b):
    X,h,m,l = b
    if X == 0 and h|m|l == 0: return 0.0
    M = (h<<16)|(m<<8)|l
    if M & 0x800000: M -= 1<<24
    return M / 2**22 * 2.0**(X-0x80)
def fit(f, a, b, deg, var, rel=True, n=2000):
    # f(var) on t in [a,b]; returns coefficients c0..cdeg in var
    t = (np.cos(np.linspace(0, math.pi, n)) + 1) / 2 * (b - a) + a
    y = f(t); w = 1/np.abs(y) if rel else np.ones_like(y)
    A = np.vstack([t**k for k in range(deg+1)]).T
    c, *_ = np.linalg.lstsq(A * w[:,None], y * w, rcond=None)
    q = [dec(enc(x)) for x in c]
    yy = sum(qk * t**k for k, qk in enumerate(q))
    err = np.max(np.abs((yy - y) / (y if rel else 1)))
    return c, err
out = []
def table(name, c, comment):
    out.append(f"; {comment}")
    out.append(f"{name}:")
    for x in reversed(c):   # highest first, for Horner
        b = enc(x)
        out.append(f"                .byte   ${b[0]:02X}, ${b[1]:02X}, ${b[2]:02X}, ${b[3]:02X}   ; {x:.10g}")
# sin(2 pi u)/u as a polynomial in w = u^2, u in (0, 0.25]
for d in (4,5):
    c, e = fit(lambda w: np.sin(2*np.pi*np.sqrt(w))/np.sqrt(w), 1e-12, 0.0625, d, 'w')
    print('sin', d, e, file=sys.stderr)
c,_ = fit(lambda w: np.sin(2*np.pi*np.sqrt(w))/np.sqrt(w), 1e-12, 0.0625, 4, 'w'); table('SINC', c, 'sin(2 pi u) = u P(u^2), |u| <= 1/4')
t15 = math.tan(math.pi/12)
for d in (3,4,5):
    c, e = fit(lambda w: np.arctan(np.sqrt(w))/np.sqrt(w), 1e-12, t15**2, d, 'w'); print('atn', d, e, file=sys.stderr)
c,_ = fit(lambda w: np.arctan(np.sqrt(w))/np.sqrt(w), 1e-12, t15**2, 4, 'w'); table('ATNC', c, 'atan(x) = x P(x^2), |x| <= tan(pi/12)')
zmax = (math.sqrt(2)-1)/(math.sqrt(2)+1)
for d in (3,4):
    c, e = fit(lambda w: np.log((1+np.sqrt(w))/(1-np.sqrt(w)))/np.sqrt(w), 1e-12, zmax**2, d, 'w'); print('log', d, e, file=sys.stderr)
c,_ = fit(lambda w: np.log((1+np.sqrt(w))/(1-np.sqrt(w)))/np.sqrt(w), 1e-12, zmax**2, 3, 'w'); table('LOGC', c, 'ln((1+z)/(1-z)) = z P(z^2), |z| <= 3 - 2 sqrt(2)')
for d in (6,7):
    c, e = fit(lambda f: 2**f, 0, 1, d, 'f'); print('exp2', d, e, file=sys.stderr)
c,_ = fit(lambda f: 2**f, 0, 1, 7, 'f'); table('EXPC', c, '2^f, 0 <= f < 1')
consts = dict(ONE=1, MONE=-1, HALF=0.5, MHALF=-0.5, QUARTER=0.25, INV2PI=1/(2*math.pi), LOG2E=1/math.log(2), LN2=math.log(2),
  SQRT3=math.sqrt(3), PI6=math.pi/6, PI2=math.pi/2, PI=math.pi, T15=t15, SQRT2=math.sqrt(2))
for k,v in consts.items():
    b = enc(v); out.append(f"{k+':':16}.byte   ${b[0]:02X}, ${b[1]:02X}, ${b[2]:02X}, ${b[3]:02X}   ; {v:.10g}")
print("\n".join(out))
