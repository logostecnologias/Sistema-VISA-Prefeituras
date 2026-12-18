"""Amplia um brasão (Real-ESRGAN x4) e torna transparente o fundo branco externo.
Uso: python brasao_tratar.py entrada saida.png [modelo.pb]
Só o branco ligado à borda vira transparente; o branco de dentro (faixa, escudo) fica.
"""
import sys
import cv2
import numpy as np

ent, sai = sys.argv[1], sys.argv[2]
modelo = sys.argv[3] if len(sys.argv) > 3 else 'C:/tmp/modelos/EDSR_x4.pb'

img = cv2.imread(ent, cv2.IMREAD_UNCHANGED)
if img.ndim == 3 and img.shape[2] == 4:  # compõe sobre branco
    a = img[:, :, 3:4].astype(np.float32) / 255
    img = (img[:, :, :3].astype(np.float32) * a + 255 * (1 - a)).astype(np.uint8)

# Real-ESRGAN x4 (RRDBNet, 6 blocos) em PyTorch
import torch
from torch import nn
import torch.nn.functional as F

class RDB(nn.Module):
    def __init__(s, nf=64, gc=32):
        super().__init__()
        s.conv1 = nn.Conv2d(nf, gc, 3, 1, 1); s.conv2 = nn.Conv2d(nf + gc, gc, 3, 1, 1)
        s.conv3 = nn.Conv2d(nf + 2 * gc, gc, 3, 1, 1); s.conv4 = nn.Conv2d(nf + 3 * gc, gc, 3, 1, 1)
        s.conv5 = nn.Conv2d(nf + 4 * gc, nf, 3, 1, 1); s.l = nn.LeakyReLU(0.2, True)
    def forward(s, x):
        x1 = s.l(s.conv1(x)); x2 = s.l(s.conv2(torch.cat((x, x1), 1)))
        x3 = s.l(s.conv3(torch.cat((x, x1, x2), 1))); x4 = s.l(s.conv4(torch.cat((x, x1, x2, x3), 1)))
        return s.conv5(torch.cat((x, x1, x2, x3, x4), 1)) * 0.2 + x

class RRDB(nn.Module):
    def __init__(s, nf=64):
        super().__init__(); s.rdb1 = RDB(nf); s.rdb2 = RDB(nf); s.rdb3 = RDB(nf)
    def forward(s, x):
        return s.rdb3(s.rdb2(s.rdb1(x))) * 0.2 + x

class RRDBNet(nn.Module):
    def __init__(s, nb=6, nf=64):
        super().__init__()
        s.conv_first = nn.Conv2d(3, nf, 3, 1, 1); s.body = nn.Sequential(*[RRDB(nf) for _ in range(nb)])
        s.conv_body = nn.Conv2d(nf, nf, 3, 1, 1); s.conv_up1 = nn.Conv2d(nf, nf, 3, 1, 1)
        s.conv_up2 = nn.Conv2d(nf, nf, 3, 1, 1); s.conv_hr = nn.Conv2d(nf, nf, 3, 1, 1)
        s.conv_last = nn.Conv2d(nf, 3, 3, 1, 1); s.l = nn.LeakyReLU(0.2, True)
    def forward(s, x):
        f = s.conv_first(x); f = f + s.conv_body(s.body(f))
        f = s.l(s.conv_up1(F.interpolate(f, scale_factor=2, mode='nearest')))
        f = s.l(s.conv_up2(F.interpolate(f, scale_factor=2, mode='nearest')))
        return s.conv_last(s.l(s.conv_hr(f)))

if modelo.endswith('.pb'):
    modelo = 'C:/tmp/modelos/RealESRGAN_x4plus_anime_6B.pth'
rede = RRDBNet()
pesos = torch.load(modelo, map_location='cpu', weights_only=True)
rede.load_state_dict(pesos.get('params_ema', pesos.get('params', pesos)))
rede.eval()
x = torch.from_numpy(cv2.cvtColor(img, cv2.COLOR_BGR2RGB).astype(np.float32) / 255).permute(2, 0, 1)[None]
with torch.no_grad():
    y = rede(x)[0].clamp(0, 1).permute(1, 2, 0).numpy()
big = cv2.cvtColor((y * 255).round().astype(np.uint8), cv2.COLOR_RGB2BGR)
h, w = big.shape[:2]

# região externa: branco (tolerante) ligado à borda
quase_branco = (big.min(axis=2) > 225).astype(np.uint8)
n, rot = cv2.connectedComponents(quase_branco, connectivity=4)
borda = set(np.unique(np.concatenate([rot[0], rot[-1], rot[:, 0], rot[:, -1]]))) - {0}
fora = np.isin(rot, list(borda)).astype(np.uint8)
# faixa de transição: até 6 px além da região externa
faixa = cv2.dilate(fora, np.ones((13, 13), np.uint8)) > 0

f = big.astype(np.float32)
# "cor para alfa" contra o branco
alfa_branco = (255 - f.min(axis=2)) / 255
alfa = np.where(faixa, alfa_branco, 1.0)
alfa = np.where(fora > 0, 0.0, alfa)
alfa = np.clip(alfa, 0, 1)
seguro = np.maximum(alfa, 1e-3)[..., None]
cor = np.where(faixa[..., None], (f - 255 * (1 - alfa[..., None])) / seguro, f)
cor = np.clip(cor, 0, 255)

out = np.dstack([cor, alfa * 255]).astype(np.uint8)
ys, xs = np.where(alfa > 0.02)
out = out[max(ys.min() - 4, 0):ys.max() + 5, max(xs.min() - 4, 0):xs.max() + 5]
cv2.imwrite(sai, out)
print(sai, out.shape[1], 'x', out.shape[0])
