# arch-install

> **Ez a régi, egy fájlos változat (v3.50), már nem fejlesztem.** Az utódja, amit használni érdemes: **[pbalee/arch](https://github.com/pbalee/arch)**.
> Ez a repó azért marad meg, mert az új telepítő innen tölti le a GRUB-témákat, a képeket, a skineket és az asztali profilokat. Ezeket a fájlokat ne töröld vagy nevezd át.

Menüvezérelt, automatizált Arch Linux telepítő UEFI gépekre. Egyetlen szkript (`install.sh`), `dialog` alapú felülettel, magyar nyelven.

## Indítás

Az Arch telepítő ISO-ról indulva, működő hálózattal, rootként:

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/pbalee/arch-install/main/install.sh)
```

A szkript csak ISO-ról, UEFI módban és rootként fut. Telepített rendszeren leáll, mielőtt bármit módosítana.

## Hogyan működik

1. **Előkészítés:** hálózat- és UEFI-ellenőrzés, gyors tükörszerverek (reflector), a live rendszer pacman beállítása, a konzolbetű igazítása a képernyő felbontásához.
2. **Kérdések:** gépnév, felhasználó, jelszavak, lemez és partíciók, fájlrendszer, asztali környezet, videókártya, GRUB-téma, extra csomagok. Minden menüből vissza lehet lépni, a végén összegző képernyő mutatja, mi fog történni.
3. **Telepítés:** a felső sávban a cím, az alsó sávban százalékos folyamatjelző látszik, közte görgetődik a napló. Az alaprendszer `pacstrap`-pel készül, utána két chroot-fázis konfigurálja a rendszert (rendszerbeállítások, majd AUR, témák, profilok).
4. **Befejezés:** a telepítés teljes időtartama és az esetleges figyelmeztetések listája (`/var/log/arch-install.log`) látszik, majd újraindítási lehetőség.

## Mit tud

- **Lemez:** teljes lemez új táblával, meglévő `/home` megtartása, vagy kézi partícióválasztás. Sorrend: EFI, root, home, swap. ext4, btrfs vagy xfs. A swap alapból a RAM fele.
- **Rendszerindító:** GRUB + os-prober (más rendszerek felismerése), választható Blackice vagy Bunnyram téma.
- **Asztali környezet:** XFCE, GNOME, KDE Plasma, vagy semmi. KDE-hez három kinézet: modern sötét (alapértelmezett, GNOME-szerű elrendezés: felső sáv + alul lebegő dokk), Endless (Windows 11-szerű) vagy alap Plasma.
- **Alap:** PipeWire, NetworkManager, Firefox, KeePassXC, qBittorrent, Audacious, VLC, Mousepad, minden fájlrendszer eszköze (gparted, ntfs, exfat, btrfs, xfs, f2fs, jfs...), `ufw` tűzfal (bejövő tiltva), zram swap.
- **Videókártya:** NVIDIA (nvidia-open), AMD, Intel.
- **Választható extrák** (a legtöbb alapból ki van jelölve; alapból üres: QEMU/KVM, FreeCAD, SolidCraft, Godot + Android SDK, Ollama, Brave, és az XFCE kivételével az XScreenSaver és az XFCE profil): LibreOffice, Steam/Lutris/Wine, QEMU/KVM, VirtualBox, FreeCAD, SolidCraft, Godot + Android SDK, Ollama, RustDesk, Chrome, Brave, Flatpak, Samba, média- és videóeszközök, extra meghajtók (`/Games`, `/Download`).
- **Utólagos telepítés:** a `bluelight-apps` paranccsal (és menüvel) az extrák később is felrakhatók vagy törölhetők pipálós listából.
- **QEMU/KVM tesztgép:** a `bluelight-vm` parancs UEFI-s Arch tesztgépet hoz létre (8 GB RAM, 6 vCPU, 80 GB lemez, 3D gyorsítás, NAT internet).

## Artix Linux (OpenRC) változat

> **Felfüggesztve, kipróbálatlan.** Ez a szkript még egyszer sem futott végig, éles gépen ne használd.

Az `artix-install.sh` ugyanez a telepítő Artix Linux ISO-hoz, OpenRC init rendszerrel (GNOME nélkül, mert az erősen systemd-függő):

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/pbalee/arch-install/main/artix-install.sh)
```

Eltérések az Arch-os változathoz képest: `basestrap`, `fstabgen`, `artix-chroot`; OpenRC-szolgáltatások (`rc-update`); az Arch `extra` tároló az `artix-archlinux-support` csomaggal; zram helyi OpenRC-szkripttel; időszinkron `chrony`, heti `fstrim` és gyorsítótár-takarítás `cronie`-val; NVIDIA-hoz `nvidia-open-dkms`. A RustDesk rendszerszolgáltatása nem érhető el.

## Aliasok és parancsok

A telepítés minden felhasználónak beállítja ezeket a rövidítéseket (`~/.bashrc`):

| Alias | Mit csinál |
| --- | --- |
| `u` | Teljes frissítés: `pacman -Syu`, majd Flatpak-frissítés, ha van (`arch-update`) |
| `y` | `yay -Syu` (AUR is), ha nincs yay, sima `sudo pacman -Syu` |
| `rem` | Takarítás (`arch-clean`): pacman-gyorsítótár (2 verzió marad), árva csomagok törlése, journal 7 napnál régebbi része |
| `in` | Csomag telepítése: `sudo pacman -S <csomag>` |
| `sr` | Újraindítás: `sudo reboot` |
| `cl` | Képernyő törlése (`clear`) |
| `e` | Kilépés (`exit`) |
| `ll` | Részletes lista, rejtett fájlokkal (`ls -lah`) |

Egyéb parancsok: `bluelight-apps` (alkalmazások utólagos telepítése/törlése pipálós listából), `bluelight-vm` (QEMU/KVM Arch tesztgép létrehozása, ha a KVM extra telepítve van).

## A repó tartalma

| Elem | Szerep |
| --- | --- |
| `install.sh` | A telepítő (Arch Linux) |
| `artix-install.sh` | A telepítő Artix Linux / OpenRC rendszerhez |
| `blackice/` | GRUB téma |
| `bunnyram/` | GRUB téma (szerverszobás háttér, a blackice alapján) |
| `gmenu_install.sh` | A Blackice téma önálló telepítője már kész rendszerre |
| `info.md` | Egy korábbi szkriptváltozat részletes leírása, több ponton elavult |
| `Pictures/` | Avatar, háttérkép, menü-ikon |
| `Winamp Skins/` | Audacious Winamp-skinek |
| `xfce-backup.tar.gz` | XFCE profil, `gnome-backup.txt`: GNOME beállítások (dconf) |

## Megjegyzések

- A témák és néhány eszköz GitHubról vagy AUR-ból töltődik le rögzített verzió nélkül, ezért egy távoli változás elronthat egy lépést. A hibák nem állítják meg a telepítést, a végén figyelmeztetésként jelennek meg.
- Lemeztitkosítás és btrfs pillanatképek nincsenek benne.
- A szkript verziója és dátuma a nyitó képernyőn látszik.

## Nyomtató (HP LaserJet M1005 MFP)

Alapból kijelölt opció: CUPS + HPLIP (+ AUR `hplip-plugin`), SANE, Simple Scan. Az első belépéskor a `bluelight-printer` elindítja a `hp-setup -i`-t; később a menüből is: „Nyomtató beállítása (HP)”.

Telepített rendszeren kézzel:

```
sudo pacman -S --needed cups hplip system-config-printer sane simple-scan
sudo systemctl enable --now cups.service
yay -S hplip-plugin
sudo hp-setup -i
```

## GRUB téma utólag

A `bluelight-apps` listájában a **GRUB téma** gomb (vagy `bluelight-apps --grub`, illetve a menüben a „GRUB téma váltása”) átváltja a rendszerindító menü témáját: Blackice / Bunnyram / nincs. A téma a repóból töltődik le, a GRUB konfigja újraíródik.

## Licenc

A saját kód (a szkriptek) MIT-licenc alatt áll, lásd a [LICENSE](LICENSE) fájlt.

A repóban lévő, mástól származó anyagokra nem az MIT-licenc vonatkozik, hanem a saját szerzőjük feltételei:

- **GRUB-témák betűtípusa:** a `blackice/` és `bunnyram/` mappa `.pf2` fájljai a [JetBrains Mono](https://github.com/JetBrains/JetBrainsMono) betűtípusból készültek, SIL Open Font License 1.1 alatt (lásd a mappákban az `OFL.txt` fájlt).
- **Blackice háttérkép:** a képen szereplő Arch-chan illusztráció ravimo munkája (pixiv). Minden jog a szerzőé.
- **Winamp-skinek:** a `Winamp Skins/` mappa skinjeit a saját szerzőik készítették, és ingyenesen terjesztették. Minden jog a szerzőiké.
