# 01 – Lokálny build forku a CI (vetva `sb2/build`, repo fork)

Cieľ: autor vie zbuildovať OpenStarbound fork na Windows, CI buildí každý push, a vieme vyrobiť
release zip s našou verziou.

## Kroky

1. Prečítaj `README.md` forku, sekciu Building (Windows: CMake 3.29+, vcpkg, preset `windows-release`
   alebo `windows-release-VS2022`). Vypíš autorovi, čo musí mať nainštalované (Visual Studio 2022 Build
   Tools, CMake, Git), a čakaj na „hotovo“.
2. Build: `cmake --preset windows-release` v `source/`, potom `cmake --build --preset windows-release`.
   Log ulož do `build/sb2-build.log`. Pri chybe oprav iba build (žiadne zmeny herného kódu) a zapíš
   príčinu do `README-sb2.md`.
3. Prvé spustenie: skopíruj `packed.pak` podľa README do `dist/assets/`, spusti klienta so Steamom
   zapnutým (Workshop FU), over v logu `[Info] Loading assets from: ... FrackinUniverse` a žiadne
   `[Error]` so `sb2`. Nainštaluj mod `python tools/local_dev.py install --starbound <dist>` z repa modu.
4. CI: `.github/workflows/build.yml` z upstream nechaj; pridaj `workflow_dispatch` input `sb2_release`
   (bool), ktorý po buildе zabalí `client/` + `server/` pre Windows a Linux do artefaktov
   `sb2-engine-<platform>-<sha>.zip`. Žiadne ďalšie joby, žiadne secrets.
5. `scripts/sb2/version.txt` s verziou forku (`0.1.0-sb2`) a `scripts/sb2/make_release.py`, ktorý
   z build výstupu a `version.txt` vyrobí zip s `sbinit.config`, bez `packed.pak` (assety sa nikdy
   nedistribuujú).
6. `README-sb2.md`: ako buildovať, ako spustiť s FU a sb2, ako vyrobiť release, odkaz na
   `docs/engine-fork.md` v repe modu.

## Odovzdanie

PR `sb2/build` → `main` forku. V popise: platforma, čas buildu, verzia VS/CMake, čo bolo treba opraviť.
Autorovi vypíš cestu k spustiteľnému súboru a potvrdenie, že FU + sb2 sa načítali.
