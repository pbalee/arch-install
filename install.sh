#!/usr/bin/env bash
# =============================================================================
#  Arch Linux automata telepítő  –  BLUELIGHT INSTALLER   (pbalee, v3.43)
#
#  Indítás (Arch ISO-ról bootolva, működő hálózattal):
#
#     bash <(curl -fsSL https://raw.githubusercontent.com/pbalee/arch-install/main/install.sh)
# =============================================================================
set -uo pipefail
SCRIPT_VERSION="v3.50"
SCRIPT_DATE="2026-12-09"

############################ BEÁLLÍTÁSOK – szabadon átírhatod ###################
GH_USER="pbalee"
GH_REPO="arch-install"
GH_BRANCH="main"
XFCE_PROFILE_URL="https://raw.githubusercontent.com/${GH_USER}/${GH_REPO}/${GH_BRANCH}/xfce-backup.tar.gz"

DEFAULT_HOSTNAME="bluelight"
DEFAULT_USER="pbalee"
TIMEZONE="Europe/Budapest"
MAIN_LOCALE="hu_HU.UTF-8"
KEYMAP="hu"
CONSOLE_FONT="ter-122b"
AUDACIOUS_SKIN="Winamp3_Classified_v5.5.wsz"   # a repó "Winamp Skins/" mappájából (üres/hiányzó = az első .wsz)
SOLIDCRAFT_URL="https://github.com/bherbruck/solidcraft/releases/latest/download"
MIRROR_COUNTRIES="Hungary,Austria,Slovakia,Czechia,Germany,Romania"   # reflector tükrök

ESP_SIZE_GIB=1          # EFI/boot partíció mérete (új partíciózásnál)
DEFAULT_ROOT_GIB=75     # root alapméret, ha külön /home is lesz

# Extra meghajtók (opcionális, fstab-ba kerülnek, nofail-lel)
GAMES_UUID="9471a888-07ec-45ed-b516-eb6aa1513a64"   # ext4, /Games
DOWNLOAD_UUID="7460557760554152"                    # ntfs, /Download

LOG_FILE="/tmp/arch-install.log"
BACKTITLE="Arch Linux Telepítő  ::  BLUELIGHT SYSTEM"
#################################################################################

export LANG=C.UTF-8
RST=$'\e[0m'; RED=$'\e[1;31m'; GRN=$'\e[1;32m'; YEL=$'\e[1;33m'
BLU=$'\e[1;34m'; CYN=$'\e[1;36m'; WHT=$'\e[1;37m'

step() { printf '\n%s==>%s %s%s%s\n' "$BLU" "$RST" "$CYN" "$*" "$RST"; }

# ---- Folyamatjelző: felső (zöld) címsor + alsó (zöld/kék) százalékos sáv, a kettő között görgetődik a napló ----
PROG_ON=0
pbar() {   # pbar <százalék> <felirat>
  (( PROG_ON )) || return 0
  local p=$1 lab=${2:-} w f
  (( p > 100 )) && p=100
  w=$(( PROG_COLS - 9 )); f=$(( w * p / 100 ))
  printf '\e7\e[%d;1H\e[0;97;44m %3d%% \e[0m\e[42m%*s\e[44m%*s\e[0m\e[%d;8H\e[1;97m%s\e[0m\e8' \
    "$PROG_ROWS" "$p" "$f" "" "$(( w - f ))" "" "$PROG_ROWS" "${lab:0:$(( w - 2 ))}" 2>/dev/null
}
prog_init() {
  [[ -t 1 ]] || return 0
  PROG_ROWS=$(tput lines 2>/dev/null || echo 25); PROG_COLS=$(tput cols 2>/dev/null || echo 80)
  (( PROG_ROWS >= 12 )) || return 0
  PROG_ON=1
  printf '\e[0m\e[2J\e[1;1H\e[42;30m%-*s\e[0m' "$PROG_COLS" "  ARCH LINUX TELEPÍTŐ  ::  BLUELIGHT SYSTEM  ($SCRIPT_VERSION)"
  printf '\e[2;%dr\e[2;1H' "$(( PROG_ROWS - 1 ))"
  pbar 0 "Indítás..."
}
prog_end() { (( PROG_ON )) && printf '\e[r\e[0m\e[2J\e[1;1H'; PROG_ON=0; }
ok()   { printf '%s [OK]%s %s\n' "$GRN" "$RST" "$*"; }
WARN_FILE="/tmp/arch-install-warnings.txt"
warn() { printf '%s [!]%s %s\n' "$YEL" "$RST" "$*" >&2; printf '%s\n' "$*" >> "$WARN_FILE"; }
die()  { prog_end 2>/dev/null; printf '\n%s [HIBA]%s %s\n' "$RED" "$RST" "$*" >&2; exit 1; }
must() { "$@" || die "Sikertelen parancs: $*  (napló: $LOG_FILE)"; }
# Parancs futtatása pty-n keresztül: marad a szín / ILoveCandy, közben naplózódik.
run_logged() { script -qefa -c "$(printf '%q ' "$@")" "$LOG_FILE"; }
cancel() { clear; printf '%sA telepítés megszakítva.%s\n' "$YEL" "$RST"; exit 1; }

# ---------------------------------------------------------------- dialog -----
d()    { dialog --backtitle "$BACKTITLE" --cr-wrap --no-collapse "$@" 3>&1 1>&2 2>&3; }
yn()   { d --title "$1" --yesno "$2" 0 0; }
ynn()  { d --title "$1" --defaultno --yesno "$2" 0 0; }
msg()  { d --title "$1" --msgbox "$2" 0 0; }
menu() { local t=$1 q=$2; shift 2; d --title "$t" --menu "$q" 0 0 0 "$@"; }
ask()  { d --title "$1" --inputbox "$2" 0 70 "${3:-}"; }

ask_int() {
  local v
  while true; do
    v=$(ask "$1" "$2" "$3") || return 1
    if [[ $v =~ ^[0-9]{1,6}$ ]] && (( 10#$v >= $4 && 10#$v <= $5 )); then v=$((10#$v)); printf '%s' "$v"; return 0; fi
    msg "Hibás érték" "Egész számot adj meg ($4 – $5 között)."
  done
}

ask_password() {
  local a b
  while true; do
    a=$(d --insecure --title "$1" --passwordbox "Jelszó:" 0 50) || return 1
    b=$(d --insecure --title "$1" --passwordbox "Jelszó újra:" 0 50) || return 1
    if [[ -z $a ]]; then msg "Hiba" "A jelszó nem lehet üres."; continue; fi
    if [[ $a != "$b" ]]; then msg "Hiba" "A két jelszó nem egyezik, próbáld újra."; continue; fi
    printf '%s' "$a"; return 0
  done
}

# ---------------------------------------------------------------- logó -------
banner() {
  local cols rows i vpad pad total col
  local -a art
  cols=$(tput cols 2>/dev/null); rows=$(tput lines 2>/dev/null)
  [[ $cols =~ ^[0-9]+$ ]] || cols=80
  [[ $rows =~ ^[0-9]+$ ]] || rows=24
  mapfile -t art <<'ART'
                .-'''''''''''-.
          .-''      .-----.      ''-.
       .'                             '.
.--.  /                                 \  .--.
/    \|           .---------.           |/    \
|  () |                                 | ()  |
|  () |                                 | ()  |
|  () |.------------.     .------------.| ()  |
|  () || _|-.  /\   |-----| _|-.  /\   || ()  |
|  () || |_  _/  \  |     | |_  _/  \  || ()  |
|  () ||   '-' /__\ |     |   '-' /__\ || ()  |
\    /|'------------'     '------------'|\    /
       \          '-._____.-'          /
          '-.                     .-'
             '-._______________.-'
ART
  local -a txt=(
    "B L U E L I G H T   ::   A R C H   I N S T A L L E R"
    "[ Customized by pbalee ]"
    ""
    "Arch Linux Automata Telepítő  |  Blackice / Bunnyram GRUB  |  UEFI"
    "${SCRIPT_VERSION}  ·  ${SCRIPT_DATE}"
    ""
    "Nyomj Entert a folytatáshoz..."
  )
  total=$(( ${#art[@]} + 1 + ${#txt[@]} ))
  vpad=$(( (rows - total) / 2 )); (( vpad < 0 )) && vpad=0
  clear
  for ((i = 0; i < vpad; i++)); do printf '\n'; done
  # a logó egy blokként, azonos bal margóval (hogy ne torzuljon)
  pad=$(( (cols - 41) / 2 )); (( pad < 0 )) && pad=0
  printf '%s' "$CYN"
  for i in "${!art[@]}"; do printf '%*s%s\n' "$pad" '' "${art[$i]}"; done
  printf '%s\n' "$RST"
  for i in "${!txt[@]}"; do
    case $i in 0) col=$WHT ;; 4) col=$CYN ;; *) col=$RST ;; esac
    pad=$(( (cols - ${#txt[$i]}) / 2 )); (( pad < 0 )) && pad=0
    if (( i == ${#txt[@]} - 1 )); then
      printf '%*s%s%s%s ' "$pad" '' "$col" "${txt[$i]}" "$RST"
    else
      printf '%*s%s%s%s\n' "$pad" '' "$col" "${txt[$i]}" "$RST"
    fi
  done
}

# ------------------------------------------------------- pacman.conf --------
tune_pacman() {
  local f=$1
  sed -i 's/^#Color$/Color/' "$f"
  grep -q '^ILoveCandy' "$f" || sed -i '/^Color$/a ILoveCandy' "$f"
  sed -i 's/^#VerbosePkgLists/VerbosePkgLists/' "$f"
  sed -i 's/^#\?ParallelDownloads.*/ParallelDownloads = 9/' "$f"
  sed -i '/^#\[multilib\]$/,/^#Include/ s/^#//' "$f"
  if ! grep -q '^\[multilib\]' "$f"; then
    printf '\n[multilib]\nInclude = /etc/pacman.d/mirrorlist\n' >> "$f"
  fi
}

# ------------------------------------------------------- előkészítés --------
preflight() {
  [[ $EUID -eq 0 ]] || die "Rootként futtasd!"
  [[ -d /sys/firmware/efi ]] || die "A gép nem UEFI módban indult."
  command -v pacstrap >/dev/null || die "Ez a szkript az Arch Linux telepítő ISO-ról fut."

  step "Hálózat ellenőrzése"
  curl -fsS --max-time 10 -o /dev/null https://archlinux.org || die "Nincs internet."
  ok "Van internet."
  timedatectl set-ntp true 2>/dev/null || true

  step "Gyors tükörszerverek kiválasztása (reflector)"
  if command -v reflector >/dev/null; then
    if timeout 120 reflector --country "$MIRROR_COUNTRIES" --protocol https --age 24 --latest 15 --sort rate \
         --save /etc/pacman.d/mirrorlist.new >>"$LOG_FILE" 2>&1 && grep -q '^Server' /etc/pacman.d/mirrorlist.new; then
      mv /etc/pacman.d/mirrorlist.new /etc/pacman.d/mirrorlist
      ok "Tükörlista frissítve."
    else
      rm -f /etc/pacman.d/mirrorlist.new
      warn "A reflector nem sikerült, marad az alap tükörlista."
    fi
  fi

  step "Live rendszer pacman beállítása"
  tune_pacman /etc/pacman.conf
  must pacman -Sy --noconfirm
  must pacman -S --noconfirm --needed archlinux-keyring dialog gptfdisk terminus-font
  set_console
  ok "Kész."
}

set_console() {
  # A betűméret a képernyő felbontásához igazodik (a framebuffer méretéből), hogy a felület kitöltse a képernyőt
  local w
  w=$(cut -d, -f1 /sys/class/graphics/fb0/virtual_size 2>/dev/null)
  if [[ $w =~ ^[0-9]+$ ]]; then
    if   (( w >= 3000 )); then CONSOLE_FONT=ter-132b
    elif (( w >= 1900 )); then CONSOLE_FONT=ter-128b
    elif (( w >= 1500 )); then CONSOLE_FONT=ter-124b
    fi
  fi
  setfont "$CONSOLE_FONT" 2>/dev/null || setfont lat2-16 2>/dev/null || true
  loadkeys "$KEYMAP" 2>/dev/null || true
}

# ------------------------------------------------------- lemez-listák -------
live_disk_name() {
  local src
  src=$(findmnt -no SOURCE /run/archiso/bootmnt 2>/dev/null || true)
  [[ -n $src ]] && lsblk -no PKNAME "$src" 2>/dev/null | head -n1
  return 0
}

# Egy lsblk-oszlop lekérése eval nélkül (a címke/modell lehet bármi)
lsf() { lsblk -dnpo "$1" "$2" 2>/dev/null | head -n1 | sed 's/[[:space:]]*$//'; }

list_disks() {
  local live dev
  live=$(live_disk_name)
  while read -r dev; do
    [[ -n $live && ${dev##*/} == "$live" ]] && continue
    printf '%s\n%s\n' "$dev" "$(lsf SIZE "$dev")  $(lsf MODEL "$dev")"
  done < <(lsblk -dpnro NAME,TYPE | awk '$2=="disk" && $1 !~ /zram|\/loop|\/sr[0-9]/ {print $1}')
}

USED_PARTS=()
list_parts() {
  local live dev parent
  live=$(live_disk_name)
  while read -r dev; do
    parent=$(lsf PKNAME "$dev")
    [[ -n $live && ${parent##*/} == "$live" ]] && continue
    [[ " ${USED_PARTS[*]-} " == *" $dev "* ]] && continue
    printf '%s\n%s\n' "$dev" "$(lsf SIZE "$dev")  $(lsf FSTYPE "$dev")  $(lsf LABEL "$dev")"
  done < <(lsblk -pnro NAME,TYPE | awk '$2=="part"{print $1}')
}

pick_part() {
  local -a items
  mapfile -t items < <(list_parts)
  (( ${#items[@]} > 0 )) || { msg "Hiba" "Nem találtam szabad partíciót."; return 1; }
  menu "$1" "$2" "${items[@]}"
}

part_path() {
  if [[ $1 =~ [0-9]$ ]]; then printf '%sp%s' "$1" "$2"; else printf '%s%s' "$1" "$2"; fi
}

pick_fs() {
  menu "$1" "Melyik fájlrendszert használjuk?" \
    ext4  "Ext4  - megbízható, alapértelmezett" \
    btrfs "Btrfs - pillanatképek, tömörítés" \
    xfs   "XFS   - nagy fájlokhoz, gyors"
}

# ---------------------------------------------------------- kérdések --------
ask_basics() {
  while true; do
    HOSTNAME_=$(ask "Gépnév" "Add meg a gép nevét (hostname):" "$DEFAULT_HOSTNAME") || cancel
    [[ $HOSTNAME_ =~ ^[a-zA-Z0-9][a-zA-Z0-9-]{0,62}$ ]] && break
    msg "Hibás gépnév" "Csak betű, szám és kötőjel lehet benne."
  done
  while true; do
    USERNAME_=$(ask "Felhasználó" "Add meg a felhasználónevet (kisbetűkkel):" "$DEFAULT_USER") || cancel
    [[ $USERNAME_ =~ ^[a-z_][a-z0-9_-]{0,31}$ ]] && break
    msg "Hibás név" "Kisbetű, szám, _ és - lehet benne, betűvel kezdődjön."
  done
  ROOTPW=$(ask_password "ROOT jelszó") || cancel
  USERPW=$(ask_password "Jelszó a(z) $USERNAME_ felhasználónak") || cancel
}

ask_software() {
  DE=$(menu "Asztali környezet" "Milyen asztali környezetet szeretnél?" \
      xfce  "XFCE   - könnyű, gyors, Whisker menü (alapértelmezett)" \
      gnome "GNOME  - modern, letisztult" \
      kde   "KDE Plasma - testreszabható" \
      none  "Nincs  - csak konzolos rendszer") || cancel

  GPU=$(menu "Videókártya" "Milyen grafikus kártya van a gépben?" \
      other  "Egyéb / alap (nincs extra driver)" \
      nvidia "NVIDIA (nvidia-open, RTX 20xx / GTX 16xx és újabb)" \
      amd    "AMD (mesa + vulkan-radeon)" \
      intel  "Intel (mesa + vulkan-intel + media driver)") || cancel

  GRUBTHEME=$(menu "GRUB téma" "Melyik GRUB témát használjuk?" \
      blackice    "Blackice (a saját GitHub-repódból)" \
      bunnyram    "Bunnyram (a saját GitHub-repódból, szerverszobás háttér)" \
      none        "Nincs téma (alap GRUB)") || cancel

  KDELOOK=modern
  if [[ $DE == kde ]]; then
    KDELOOK=$(menu "KDE kinézet" "Milyen kinézetet kapjon a KDE Plasma?" \
        modern  "Modern sötét - GNOME-szerű elrendezés: felső sáv + lebegő dokk alul (alapértelmezett)" \
        endless "Endless    - Windows 11-szerű téma" \
        none    "Alap Plasma (Breeze)") || cancel
  fi

  DARKTHEME=none
  if [[ $DE == xfce ]]; then
    DARKTHEME=$(menu "Sötét téma" "Melyik sötét témát használjuk az XFCE-ben?\n(GTK + ablakkeret + Papirus-Dark ikonok + Qt-programok is)" \
        arc     "Arc-Dark      - klasszikus, kékesszürke (alapértelmezett)" \
        materia "Materia-dark  - Material Design, élénkebb kiemelés" \
        none    "Nincs         - alap (világos) téma") || cancel
  fi

  # id | rövid név | mit tartalmaz (a lista alján látszik a kijelölt tételnél) | alapból kijelölt
  XI=(
    "office|Irodai csomag: LibreOffice|LibreOffice (szövegszerkesztő, táblázat, bemutató) + magyar nyelvi csomagok|on"
    "gaming|Játékok: Steam, Lutris, Wine|Steam, Lutris, Wine (+Mono/Gecko), GameMode, Gamescope, MangoHud, ProtonUp-Qt|on"
    "printer|Nyomtató: HP LaserJet M1005 MFP|CUPS + HPLIP (+plugin), SANE, Simple Scan; a nyomtató beállítása (hp-setup) az első belépéskor|on"
    "kvm|Virtuális gépek: QEMU/KVM|QEMU/KVM + virt-manager + libvirt + bluelight-vm parancs (kész Arch tesztgép)|off"
    "vbox|Virtuális gépek: VirtualBox|VirtualBox + DKMS modulok (a QEMU/KVM helyett vagy mellett)|on"
    "aur|AUR segéd: yay|yay (AUR csomagok kezelése parancssorból)|on"
    "rustdesk|Távoli asztal: RustDesk|RustDesk (AUR) + rendszerszolgáltatás; Plasma/Wayland alatt instabil lehet|on"
    "glava|Hangvizualizáló: GLava|GLava az asztalon (AUR); XFCE-nél ksuperkey-jel|on"
    "screensaver|Képernyőkímélő: XScreenSaver (XFCE)|XScreenSaver GL Matrix, 10 perc után indul, energiagazdálkodás kikapcsolva|off"
    "flatpak|Flatpak + Flathub|Flatpak támogatás és a Flathub tároló|on"
    "samba|Fájlmegosztás: Samba|Samba (WORKGROUP) + tűzfalnyitás a 137-139, 445 portokon|on"
    "media|Média eszközök|yt-dlp, ffmpeg, GStreamer kodekek, Drawing|on"
    "video|Videó: Kdenlive, Shotcut, OBS|Kdenlive, Shotcut, OBS Studio, LosslessCut, Screenkey|on"
    "freecad|CAD: FreeCAD|FreeCAD|off"
    "devtools|Fejlesztés: Godot + Android SDK|Godot (+Mono), JDK 17, Android SDK/NDK, adb (exporthoz)|off"
    "ollama|Helyi AI: Ollama|Ollama (NVIDIA-nál CUDA-val) – nagy letöltés|off"
    "chrome|Böngésző: Google Chrome|Google Chrome (AUR)|on"
    "brave|Böngésző: Brave|Brave (AUR)|off"
    "solidcraft|CAD: SolidCraft|SolidCraft (GitHub-os AppImage)|off"
    "profile|XFCE profil visszatöltése|A saját XFCE beállításaid letöltése a GitHub-repódból (csak XFCE)|off"
    "wxscreensaver|Képernyőkímélő: wxscreensaver|Saját Wayland képernyőkímélő a GitHub-repódból|on"
    "terep2|Játék: Terep2|Terep2 (Godot, Linux) – Google Drive-ról|on"
    "drives|Extra meghajtók (/Games, /Download)|A /Games (ext4) és /Download (NTFS) meghajtók felvétele az fstab-ba|on"
  )
  XT=(); local xi xargs=()
  for xi in "${XI[@]}"; do
    IFS='|' read -r xid xtitle xhelp xstate <<<"$xi"
    XT[$xid]=$xtitle
    # XFCE alatt a saját profil és a képernyőkímélő alapból be van kapcsolva (e nélkül az XFCE alapkinézetű)
    [[ $DE == xfce && ( $xid == profile || $xid == screensaver ) ]] && xstate=on
    # XFCE X11-en fut: ott az XScreenSaver kell, a Wayland-os wxscreensaver (swayidle) nem működne
    [[ $DE == xfce && $xid == wxscreensaver ]] && xstate=off
    [[ $DE != xfce && $xid == screensaver ]] && xstate=off
    xargs+=("$xid" "$xtitle" "$xstate" "$xhelp")
  done
  EXTRAS=$(d --separate-output --no-tags --item-help --title "Extra csomagok és szolgáltatások" \
      --checklist "Szóköz = kijelölés/törlés, Enter = tovább.\nA lista alján látod, mit tartalmaz a kijelölt tétel." 0 0 0 "${xargs[@]}") || cancel
  # XFCE-specifikus tételek: más asztali környezetnél nem települnek (XScreenSaver, XFCE-profil)
  if [[ $DE != xfce ]]; then
    EXTRAS=$(grep -vxE 'screensaver|profile' <<<"$EXTRAS")
  fi
}
declare -A XT=()
has() { grep -qx "$1" <<<"$EXTRAS"; }
need_aur() { return 0; }   # az aur_build üres listánál nem csinál semmit

ask_disk() {
  MODE=$(menu "Lemezkezelés" "Hogyan állítsuk össze a partíciókat?" \
      new      "ÚJ partíciós tábla egy lemezen (TELJES törlés, mindent újra)" \
      keephome "A lemezen lévő /home MEGTARTÁSA, a többi (EFI, root, swap) újra" \
      existing "MEGLÉVŐ partíciók kézi kiválasztása (több lemez, saját elrendezés)") || cancel

  USE_HOME=0; USE_SWAP=0; FORMAT_HOME=1; FORMAT_ESP=1
  ROOT_FS=ext4; HOME_FS=ext4; SWAP_GIB=0; ROOT_GIB=0
  ESP_PART=""; ROOT_PART=""; HOME_PART=""; SWAP_PART=""; TARGET=""
  USED_PARTS=(); DEL_PARTS=(); HOME_UUID=""
  ESP_NUM=1; ROOT_NUM=2; SWAP_NUM=3

  case $MODE in
    new)      ask_disk_new ;;
    keephome) ask_disk_keephome ;;
    *)        ask_disk_existing ;;
  esac
}

ask_disk_new() {
  local -a dm
  mapfile -t dm < <(list_disks)
  (( ${#dm[@]} > 0 )) || die "Nem találtam telepíthető lemezt."
  TARGET=$(menu "Célmeghajtó" "Melyik lemezre telepítsünk?\n(A lemez TELJES tartalma törlődni fog!)" "${dm[@]}") || cancel
  DISK_GIB=$(( $(blockdev --getsize64 "$TARGET") / 1073741824 ))
  (( DISK_GIB >= 20 )) || die "A lemez túl kicsi ($DISK_GIB GiB), legalább 20 GiB kell."

  local ram_kb ram_gib swap_def
  ram_kb=$(awk '/^MemTotal/ {print $2}' /proc/meminfo)
  ram_gib=$(( (ram_kb + 1048575) / 1048576 ))
  swap_def=$(( (ram_gib + 1) / 2 ))
  (( swap_def < 1 )) && swap_def=1
  SWAP_GIB=$(ask_int "Swap" "Swap mérete GiB-ben. Ajánlott: ${swap_def} GiB.\n0 = NINCS swap." "$swap_def" 0 64) || cancel
  (( SWAP_GIB > 0 )) && USE_SWAP=1

  if yn "Külön /home" "Legyen külön /home partíció?"; then
    USE_HOME=1
    local root_def=$DEFAULT_ROOT_GIB root_max
    root_max=$(( DISK_GIB - ESP_SIZE_GIB - SWAP_GIB - 5 ))   # legalább 5 GiB maradjon a /home-nak
    (( root_def > root_max )) && root_def=$root_max
    (( DISK_GIB < 150 && root_def > DISK_GIB / 2 )) && root_def=$(( DISK_GIB / 2 ))
    (( root_def < 15 )) && root_def=15
    (( root_max >= 15 )) || die "Nincs elég hely külön /home-hoz ($DISK_GIB GiB lemez)."
    ROOT_GIB=$(ask_int "Root mérete" "A root (/) partíció mérete GiB-ben (15 - ${root_max}).\nA /home a maradék helyet kapja." "$root_def" 15 "$root_max") || cancel
    HOME_FS=$(pick_fs "/home fájlrendszere") || cancel
  fi
  ROOT_FS=$(pick_fs "Root (/) fájlrendszere") || cancel

  ESP_PART=$(part_path "$TARGET" 1)
  ROOT_PART=$(part_path "$TARGET" 2)
  local n=3
  (( USE_HOME )) && { HOME_PART=$(part_path "$TARGET" $n); n=$((n+1)); }
  (( USE_SWAP )) && SWAP_PART=$(part_path "$TARGET" $n)
  ESP_MOUNT=/boot
}

# A /home MARAD: a mellette lévő területet számoljuk át (tiszta aritmetika, külön tesztelhető)
#   bemenet: logikai szektorméret, home start/méret (512-es egységben), lemezméret bájtban
keephome_math() {
  local lss=$1 hs512=$2 hl512=$3 disk_bytes=$4
  local gib=$(( 1073741824 / lss )) align=$(( 1048576 / lss ))
  local h_start=$(( hs512 * 512 / lss )) h_len=$(( hl512 * 512 / lss ))
  local h_end=$(( h_start + h_len - 1 )) disk_ls=$(( disk_bytes / lss ))
  ESP_S=$align
  ESP_E=$(( ESP_S + ESP_SIZE_GIB * gib - 1 ))
  ROOT_S=$(( ESP_E + 1 ))
  ROOT_E=$(( h_start - 1 ))
  ROOT_GIB=$(( (ROOT_E - ROOT_S + 1) / gib ))
  TAIL_S=$(( (h_end + 1 + align - 1) / align * align ))
  TAIL_GIB=$(( (disk_ls - 34 - TAIL_S) / gib ))
  (( TAIL_GIB < 0 )) && TAIL_GIB=0
  GIB_SECT=$gib
  return 0
}

ask_disk_keephome() {
  local -a dm items=()
  mapfile -t dm < <(list_disks)
  (( ${#dm[@]} > 0 )) || die "Nem találtam lemezt."
  TARGET=$(menu "Célmeghajtó" "Melyik lemezen van a megtartandó /home partíció?\n\nA /home MARAD; a lemez TÖBBI partíciója (EFI, root, swap...)\nTÖRLŐDIK, és újra létrejön." "${dm[@]}") || cancel
  [[ $(lsblk -dno PTTYPE "$TARGET" 2>/dev/null) == gpt ]] || die "A $TARGET lemez nem GPT táblás, ez a mód csak GPT-vel működik."

  local dev
  while read -r dev; do
    items+=("$dev" "$(lsf SIZE "$dev")  $(lsf FSTYPE "$dev")  $(lsf LABEL "$dev")")
  done < <(lsblk -pnro NAME,TYPE "$TARGET" | awk '$2=="part"{print $1}')
  (( ${#items[@]} > 0 )) || die "A $TARGET lemezen nincs partíció."
  HOME_PART=$(menu "/home partíció" "Melyik partíció a megtartandó /home?" "${items[@]}") || cancel
  HOME_FS=$(blkid -s TYPE -o value "$HOME_PART" 2>/dev/null || true)
  case $HOME_FS in ext4|btrfs|xfs) ;; *) die "A $HOME_PART fájlrendszere ('${HOME_FS:-ismeretlen}') nem használható /home-nak (ext4/btrfs/xfs kell)." ;; esac
  HOME_UUID=$(blkid -s UUID -o value "$HOME_PART")
  USE_HOME=1; FORMAT_HOME=0; FORMAT_ESP=1

  local sys=/sys/class/block/${HOME_PART##*/} lss
  lss=$(blockdev --getss "$TARGET")
  keephome_math "$lss" "$(<"$sys/start")" "$(<"$sys/size")" "$(blockdev --getsize64 "$TARGET")"
  (( ROOT_GIB >= 15 )) || die "A /home előtt csak ${ROOT_GIB} GiB hely van (EFI + root), legalább 16 GiB kell.\nEnnél a /home-nál ez a mód nem használható."

  # Swap: a /home MÖGÖTTI szabad helyből
  local ram_kb ram_gib swap_def
  ram_kb=$(awk '/^MemTotal/ {print $2}' /proc/meminfo)
  ram_gib=$(( (ram_kb + 1048575) / 1048576 ))
  swap_def=$(( (ram_gib + 1) / 2 )); (( swap_def < 1 )) && swap_def=1
  (( swap_def > TAIL_GIB )) && swap_def=$TAIL_GIB
  if (( TAIL_GIB >= 1 )); then
    SWAP_GIB=$(ask_int "Swap" "A /home mögött ${TAIL_GIB} GiB szabad hely van.\nSwap mérete GiB-ben. Ajánlott: ${swap_def} GiB.\n0 = NINCS swap." "$swap_def" 0 "$TAIL_GIB") || cancel
  else
    msg "Swap" "A /home mögött nincs elég szabad hely, swap partíció nélkül telepítek."
    SWAP_GIB=0
  fi
  if (( SWAP_GIB > 0 )); then
    USE_SWAP=1
    SWAP_S=$TAIL_S
    SWAP_E=$(( SWAP_S + SWAP_GIB * GIB_SECT - 1 ))
  fi

  # Partíciószámok: a /home száma kimarad
  local hnum nums=() cand=1
  hnum=$(<"$sys/partition")
  while (( ${#nums[@]} < 3 )); do (( cand == hnum )) || nums+=("$cand"); cand=$((cand+1)); done
  ESP_NUM=${nums[0]}; ROOT_NUM=${nums[1]}; SWAP_NUM=${nums[2]}

  # Mi törlődik?
  local list=""
  while read -r dev; do
    [[ $dev == "$HOME_PART" ]] && continue
    DEL_PARTS+=("$dev")
    list+="  $dev   $(lsf SIZE "$dev")  $(lsf FSTYPE "$dev")  $(lsf LABEL "$dev")\n"
  done < <(lsblk -pnro NAME,TYPE "$TARGET" | awk '$2=="part"{print $1}')
  ynn "Törlendő partíciók" "A(z) $HOME_PART ($HOME_FS) /home MEGMARAD.\n\nEzek a partíciók TÖRLŐDNEK, majd újra létrejönnek:\n${list}\nA root ${ROOT_GIB} GiB lesz (a /home előtti teljes hely).\n\nBiztosan ezt akarod?" || cancel

  ROOT_FS=$(pick_fs "Root (/) fájlrendszere") || cancel
  ESP_PART=$(part_path "$TARGET" "$ESP_NUM")
  ROOT_PART=$(part_path "$TARGET" "$ROOT_NUM")
  (( USE_SWAP )) && SWAP_PART=$(part_path "$TARGET" "$SWAP_NUM")
  ESP_MOUNT=/boot
}

ask_disk_existing() {
  msg "Meglévő partíciók" "Válaszd ki a partíciókat. A meglévő /home adatait is itt döntheted el."
  ESP_PART=$(pick_part "EFI (boot) partíció" "Melyik az EFI System Partition (FAT32)?") || cancel
  USED_PARTS+=("$ESP_PART")
  local esp_fs; esp_fs=$(blkid -s TYPE -o value "$ESP_PART" 2>/dev/null || true)
  if [[ $esp_fs == vfat ]]; then
    ynn "EFI formázása" "Formázzam az EFI partíciót?\n\nNEM ajánlott, ha Windows is használja!" && FORMAT_ESP=1 || FORMAT_ESP=0
  else
    FORMAT_ESP=1
  fi

  ROOT_PART=$(pick_part "Root (/) partíció" "Melyik partícióra kerüljön a rendszer?") || cancel
  USED_PARTS+=("$ROOT_PART")
  ROOT_FS=$(pick_fs "Root (/) fájlrendszere") || cancel

  if yn "Külön /home" "Van külön /home partíció?"; then
    USE_HOME=1
    HOME_PART=$(pick_part "/home partíció" "Melyik partíció legyen a /home?") || cancel
    USED_PARTS+=("$HOME_PART")
    if ynn "/home formázása" "Formázzam a /home partíciót?\n\nIGEN = Minden adat törlődik tiszta lappal.\nNEM = A meglévő fájlok és beállítások MEGMARADNAK."; then
      FORMAT_HOME=1
      HOME_FS=$(pick_fs "/home fájlrendszere") || cancel
    else
      FORMAT_HOME=0
      HOME_FS=$(blkid -s TYPE -o value "$HOME_PART" 2>/dev/null || true)
      [[ -n $HOME_FS ]] || die "A $HOME_PART partíción nem ismerhető fel fájlrendszer."
    fi
  fi

  if yn "Swap" "Használjunk swap partíciót?"; then
    SWAP_PART=$(pick_part "Swap partíció" "Melyik partíció legyen a swap?") || cancel
    USED_PARTS+=("$SWAP_PART"); USE_SWAP=1
  fi

  local esp_mb; esp_mb=$(( $(blockdev --getsize64 "$ESP_PART") / 1048576 ))
  if (( FORMAT_ESP == 1 && esp_mb >= 500 )); then ESP_MOUNT=/boot; else ESP_MOUNT=/boot/efi; fi
}

# méret zárójelben: meglévő partíciónál a valós méret, új partíciónál a tervezett (GiB)
sz_dev()  { local b; b=$(blockdev --getsize64 "$1" 2>/dev/null) && [[ $b =~ ^[0-9]+$ ]] \
              && awk -v b="$b" 'BEGIN{printf "(%.1f GiB)", b/1073741824}'; }
sz_plan() { printf '(kb. %s GiB)' "$1"; }

confirm_all() {
  local s="" esp_sz root_sz home_sz swap_sz dsk
  dsk=$(blockdev --getsize64 "$TARGET" 2>/dev/null) && DISK_GIB=$(( dsk / 1073741824 ))
  case $MODE in
    new)
      esp_sz=$(sz_plan "$ESP_SIZE_GIB")
      if (( USE_HOME )); then
        root_sz=$(sz_plan "$ROOT_GIB")
        home_sz=$(sz_plan $(( DISK_GIB - ESP_SIZE_GIB - ROOT_GIB - SWAP_GIB )))
      else
        root_sz=$(sz_plan $(( DISK_GIB - ESP_SIZE_GIB - SWAP_GIB )))
      fi
      swap_sz=$(sz_plan "$SWAP_GIB") ;;
    keephome)
      esp_sz=$(sz_plan "$ESP_SIZE_GIB"); root_sz=$(sz_plan "$ROOT_GIB")
      home_sz=$(sz_dev "$HOME_PART"); swap_sz=$(sz_plan "$SWAP_GIB") ;;
    *)
      esp_sz=$(sz_dev "$ESP_PART"); root_sz=$(sz_dev "$ROOT_PART")
      home_sz=$(sz_dev "$HOME_PART"); swap_sz=$(sz_dev "$SWAP_PART") ;;
  esac
  s+="Gépnév:         $HOSTNAME_\n"
  s+="Felhasználó:    $USERNAME_\n"
  s+="Asztali:        $DE     Videókártya: $GPU\n"
  s+="Rendszerindító téma (GRUB): $GRUBTHEME\n"
  [[ $DE == kde ]] && s+="KDE kinézet:    $KDELOOK\n"
  s+="\nTELEPÍTENDŐ EXTRÁK:\n"
  if [[ -n $EXTRAS ]]; then
    local x; while read -r x; do [[ -n $x ]] && s+="   [x] ${XT[$x]:-$x}\n"; done <<<"$EXTRAS"
  else
    s+="   (nincs kijelölve extra)\n"
  fi
  s+="\n"
  case $MODE in
    new)      s+="LEMEZ:  $TARGET  ($DISK_GIB GiB)  --  a TELJES tartalma TÖRLŐDIK!\n" ;;
    keephome) s+="LEMEZ:  $TARGET  ($DISK_GIB GiB)  --  a /home MARAD, törlődik: ${DEL_PARTS[*]}\n" ;;
    *)        s+="LEMEZ:  meglévő partíciók használata\n" ;;
  esac
  s+="  EFI   $ESP_PART  ->  $ESP_MOUNT   $( ((FORMAT_ESP)) && echo '[FORMÁZÁS]' || echo '[megmarad]' )  $esp_sz\n"
  s+="  root  $ROOT_PART  ($ROOT_FS)   [FORMÁZÁS]  $root_sz\n"
  if (( USE_HOME )); then
    s+="  home  $HOME_PART  ($HOME_FS)   $( ((FORMAT_HOME)) && echo '[FORMÁZÁS]' || echo '[ADATOK MEGMARADNAK]' )  $home_sz\n"
  else
    s+="  home  (nincs külön partíció – a root kapja a helyet)\n"
  fi
  if (( USE_SWAP )); then s+="  swap  $SWAP_PART  $swap_sz\n"; else s+="  swap  (nincs)\n"; fi
  s+="\nElindítsuk a telepítést?"
  dialog --backtitle "$BACKTITLE" --cr-wrap --no-collapse --defaultno \
         --title "Összegzés" --yesno "$s" 0 0 || cancel
}

# ----------------------------------------------------- lemezműveletek -------
mkfs_any() {
  case $1 in
    ext4)  must mkfs.ext4 -q -F -L "$3" "$2" ;;
    btrfs) must mkfs.btrfs -q -f -L "$3" "$2" ;;
    xfs)   must mkfs.xfs -q -f -L "$3" "$2" ;;
  esac
}

prepare_disks() {
  step "Előző csatolások és swap leválasztása"
  swapoff -a 2>/dev/null || true
  umount -R /mnt 2>/dev/null || true

  if [[ $MODE == new ]]; then
    step "Particionálás: $TARGET"
    must wipefs -af "$TARGET"
    must sgdisk --zap-all "$TARGET"
    must sgdisk -n "1:0:+${ESP_SIZE_GIB}G" -t 1:ef00 -c 1:EFI "$TARGET"
    if (( USE_HOME )); then
      must sgdisk -n "2:0:+${ROOT_GIB}G" -t 2:8300 -c 2:root "$TARGET"
      if (( USE_SWAP )); then
        must sgdisk -n "3:0:-${SWAP_GIB}G" -t 3:8300 -c 3:home "$TARGET"
        must sgdisk -n "4:0:0" -t 4:8200 -c 4:swap "$TARGET"
      else
        must sgdisk -n "3:0:0" -t 3:8300 -c 3:home "$TARGET"
      fi
    else
      if (( USE_SWAP )); then
        must sgdisk -n "2:0:-${SWAP_GIB}G" -t 2:8300 -c 2:root "$TARGET"
        must sgdisk -n "3:0:0" -t 3:8200 -c 3:swap "$TARGET"
      else
        must sgdisk -n "2:0:0" -t 2:8300 -c 2:root "$TARGET"
      fi
    fi
    partprobe "$TARGET" 2>/dev/null || true
    udevadm settle
    sleep 2
  elif [[ $MODE == keephome ]]; then
    step "Partíciók újraépítése: $TARGET  (a /home érintetlen marad)"
    local dev num
    for dev in "${DEL_PARTS[@]}"; do
      num=$(<"/sys/class/block/${dev##*/}/partition")
      must sgdisk -d "$num" "$TARGET"
    done
    must sgdisk -n "${ESP_NUM}:${ESP_S}:${ESP_E}"   -t "${ESP_NUM}:ef00"  -c "${ESP_NUM}:EFI"  "$TARGET"
    must sgdisk -n "${ROOT_NUM}:${ROOT_S}:${ROOT_E}" -t "${ROOT_NUM}:8300" -c "${ROOT_NUM}:root" "$TARGET"
    (( USE_SWAP )) && must sgdisk -n "${SWAP_NUM}:${SWAP_S}:${SWAP_E}" -t "${SWAP_NUM}:8200" -c "${SWAP_NUM}:swap" "$TARGET"
    partprobe "$TARGET" 2>/dev/null || true
    udevadm settle
    sleep 2
    [[ $(blkid -s UUID -o value "$HOME_PART" 2>/dev/null) == "$HOME_UUID" ]] \
      || die "A /home partíció azonosítója megváltozott – leállok, hogy ne sérüljön az adat."
    for dev in "$ESP_PART" "$ROOT_PART" ${SWAP_PART:+"$SWAP_PART"}; do wipefs -af "$dev" >/dev/null 2>&1 || true; done
  fi

  step "Formázás"
  (( FORMAT_ESP )) && must mkfs.fat -F32 -n EFI "$ESP_PART"
  mkfs_any "$ROOT_FS" "$ROOT_PART" root
  if (( USE_HOME && FORMAT_HOME )); then mkfs_any "$HOME_FS" "$HOME_PART" home; fi
  if (( USE_SWAP )); then must mkswap -L swap "$SWAP_PART"; must swapon "$SWAP_PART"; fi

  step "Csatolás"
  must mount -o noatime "$ROOT_PART" /mnt
  must mkdir -p "/mnt$ESP_MOUNT"
  must mount "$ESP_PART" "/mnt$ESP_MOUNT"
  if (( USE_HOME )); then
    must mkdir -p /mnt/home
    must mount -o noatime "$HOME_PART" /mnt/home
  fi
  ok "Lemezek előkészítve."
}

# ----------------------------------------------------------- csomagok -------
build_package_list() {
  local ucode=""
  grep -q GenuineIntel /proc/cpuinfo && ucode=intel-ucode
  grep -q AuthenticAMD /proc/cpuinfo && ucode=amd-ucode

  # ---- KÖZÖS alap (minden asztali környezethez) ----
  PKGS=(base base-devel linux linux-firmware linux-headers $ucode terminus-font
        nano micro git sudo curl wget networkmanager
        grub efibootmgr os-prober dosfstools ntfs-3g exfatprogs e2fsprogs
        bash-completion man-db man-pages pacman-contrib reflector
        htop glances duf inxi lsb-release mc unzip unrar 7zip
        udisks2 gvfs gvfs-afc gvfs-dnssd gvfs-gphoto2 gvfs-mtp gvfs-nfs gvfs-smb gvfs-wsdd
        gnome-disk-utility bluez bluez-utils yad dialog ufw zram-generator
        pipewire pipewire-alsa pipewire-pulse pipewire-jack wireplumber gst-plugin-pipewire pavucontrol
        noto-fonts noto-fonts-emoji ttf-dejavu ttf-liberation
        firefox firefox-i18n-hu keepassxc qbittorrent audacious vlc okular fastfetch accountsservice
        file-roller mousepad adwaita-icon-theme xdg-user-dirs xorg-xrandr
        hunspell-hu aspell-hu mythes-hu)
  # Sötét téma + Qt/Kvantum (XFCE és GNOME alatt)
  [[ $DE == xfce || $DE == gnome ]] && PKGS+=(materia-gtk-theme papirus-icon-theme kvantum kvantum-qt5 kvantum-theme-materia)

  # Lemez- és fájlrendszer-eszközök (minden esetben)
  PKGS+=(gparted dosfstools ntfs-3g exfatprogs btrfs-progs xfsprogs f2fs-tools jfsutils nilfs-utils
         udftools mtools gpart polkit)

  # ---- ASZTALI KÖRNYEZET: itt vannak szétválasztva az XFCE-s és a GNOME-os csomagok ----
  case $DE in
    xfce)  PKGS+=(xorg-server
                  xfce4-session xfce4-settings xfce4-panel xfce4-appfinder xfce4-power-manager
                  xfce4-taskmanager xfce4-terminal xfce4-notifyd xfce4-screenshooter xfce4-pulseaudio-plugin
                  xfce4-whiskermenu-plugin xfconf xfdesktop xfwm4
                  thunar thunar-archive-plugin thunar-media-tags-plugin thunar-volman
                  ristretto parole mugshot galculator
                  lightdm lightdm-gtk-greeter numlockx blueman network-manager-applet) ;;
    gnome) PKGS+=(xorg-server gdm
                  gnome-tweaks extension-manager dconf-editor gnome-browser-connector gnome-shell-extensions sassc ttf-jetbrains-mono ttf-fira-code
                  gnome-shell-extension-appindicator
                  baobab evolution loupe malcontent nautilus papers
                  snapshot sushi tecla yelp
                  gnome-backgrounds gnome-calculator gnome-calendar gnome-characters gnome-clocks
                  gnome-color-manager gnome-console gnome-control-center
                  gnome-font-viewer gnome-keyring gnome-logs gnome-menus
                  gnome-remote-desktop gnome-session gnome-settings-daemon gnome-shell gnome-software
                  gnome-system-monitor gnome-text-editor gnome-user-docs
                  gvfs-goa gvfs-onedrive xdg-desktop-portal-gnome xdg-user-dirs-gtk) ;;
    kde)   PKGS+=(xorg-server plasma-meta sddm konsole dolphin kate ark kvantum git galculator)
           [[ $KDELOOK == modern ]] && PKGS+=(papirus-icon-theme qt6-svg qt6-virtualkeyboard qt6-multimedia-ffmpeg) ;;
  esac

  case $GPU in
    nvidia) PKGS+=(nvidia-open nvidia-settings nvidia-utils lib32-nvidia-utils opencl-nvidia libva-nvidia-driver) ;;
    amd)    PKGS+=(mesa lib32-mesa vulkan-radeon lib32-vulkan-radeon libva-mesa-driver) ;;
    intel)  PKGS+=(mesa lib32-mesa intel-media-driver vulkan-intel lib32-vulkan-intel) ;;
    other)  has gaming && PKGS+=(mesa lib32-mesa vulkan-swrast lib32-vulkan-swrast) ;;
  esac

  # ---- Választható csoportok ----
  has office  && PKGS+=(libreoffice-fresh libreoffice-fresh-hu)
  has gaming  && PKGS+=(steam lutris gamemode lib32-gamemode gamescope mangohud wine wine-gecko wine-mono
                        lib32-freetype2 lib32-gnutls lib32-libglvnd lib32-vulkan-icd-loader)
  has vbox    && PKGS+=(virtualbox virtualbox-host-dkms)
  has kvm     && PKGS+=(qemu-desktop libvirt edk2-ovmf virt-manager virt-install dnsmasq libosinfo swtpm)
  has printer && PKGS+=(cups hplip system-config-printer sane simple-scan)
  has freecad && PKGS+=(freecad)
  has solidcraft && PKGS+=(fuse2 fuse3)
  has flatpak && PKGS+=(flatpak)
  has samba   && PKGS+=(samba)
  has media   && PKGS+=(yt-dlp ffmpeg gst-libav gst-plugins-bad gst-plugins-ugly gst-thumbnailers drawing)
  has video   && PKGS+=(kdenlive shotcut obs-studio screenkey)
  has devtools && PKGS+=(godot godot-mono jdk17-openjdk android-tools)
  if has ollama; then
    PKGS+=(ollama)
    [[ $GPU == nvidia ]] && PKGS+=(ollama-cuda)
  fi
  [[ $DE == xfce ]] && has screensaver && PKGS+=(xscreensaver)
  if [[ $DE == xfce && $DARKTHEME == arc ]]; then
    PKGS+=(arc-gtk-theme)
  fi
}

filter_packages() {
  declare -A HAVE=()
  local p
  while read -r p; do HAVE["$p"]=1; done < <(pacman -Slq; pacman -Sgq)
  declare -A SEEN=()
  FINAL=(); SKIPPED=()
  for p in "${PKGS[@]}"; do
    [[ -n ${SEEN[$p]:-} ]] && continue
    SEEN["$p"]=1
    if [[ -n ${HAVE[$p]:-} ]]; then FINAL+=("$p"); else SKIPPED+=("$p"); fi
  done
  if (( ${#SKIPPED[@]} )); then
    warn "Nem található csomagok (kihagyva): ${SKIPPED[*]}"
    printf 'KIHAGYOTT: %s\n' "${SKIPPED[*]}" >> "$LOG_FILE"
  fi
}

install_base() {
  step "Csomaglisták összeállítása és pacstrap"
  build_package_list
  filter_packages
  
  local n=0
  until run_logged pacstrap -K /mnt "${FINAL[@]}"; do
    n=$((n+1))
    (( n >= 3 )) && die "A pacstrap háromszor is hibázott (napló: $LOG_FILE)."
    warn "pacstrap hiba, újrapróbálom ($n/3)..."
    sleep 5
  done

  step "fstab generálás és extra lemezek"
  must genfstab -U /mnt > /mnt/etc/fstab
  if has drives; then
    must mkdir -p /mnt/Games /mnt/Download
    cat >> /mnt/etc/fstab <<EOF
UUID=${GAMES_UUID} /Games ext4 defaults,noatime,nofail,x-gvfs-show,x-gvfs-name=Games 0 2
UUID=${DOWNLOAD_UUID} /Download ntfs3 defaults,noatime,uid=1000,gid=1000,umask=022,nofail,x-gvfs-show,x-gvfs-name=Downloads 0 0
EOF
  fi

  tune_pacman /mnt/etc/pacman.conf
  sed -i "s/^#\?MAKEFLAGS=.*/MAKEFLAGS=\"-j$(nproc)\"/" /mnt/etc/makepkg.conf
}

# ---------------------------------------------------- chroot szkript --------
write_chroot_script() {
  local home_new=1
  (( USE_HOME && FORMAT_HOME == 0 )) && home_new=0
  {
    printf 'I_HOST=%q\n'  "$HOSTNAME_"
    printf 'I_USER=%q\n'  "$USERNAME_"
    printf 'I_DE=%q\n'    "$DE"
    printf 'I_GPU=%q\n'   "$GPU"
    printf 'I_EXTRAS=%q\n' "$EXTRAS"
    printf 'I_TZ=%q\n'    "$TIMEZONE"
    printf 'I_LOCALE=%q\n' "$MAIN_LOCALE"
    printf 'I_KEYMAP=%q\n' "$KEYMAP"
    printf 'I_FONT=%q\n'    "$CONSOLE_FONT"
    printf 'I_ESP=%q\n'   "$ESP_MOUNT"
    printf 'I_ESP_FORMATTED=%q\n' "$FORMAT_ESP"
    printf 'I_HOME_NEW=%q\n' "$home_new"
    printf 'I_XFCE_URL=%q\n' "$XFCE_PROFILE_URL"
    printf 'I_MIRRORS=%q\n' "$MIRROR_COUNTRIES"
    printf 'I_GRUBTHEME=%q\n' "$GRUBTHEME"
    printf 'I_DARK=%q\n' "$DARKTHEME"
    printf 'I_KDELOOK=%q\n' "$KDELOOK"
    printf 'I_AUD_SKIN=%q\n' "$AUDACIOUS_SKIN"
    printf 'I_SC_URL=%q\n' "$SOLIDCRAFT_URL"
    printf 'I_GH_USER=%q\n' "$GH_USER"
    printf 'I_GH_REPO=%q\n' "$GH_REPO"
    printf 'I_GH_BRANCH=%q\n' "$GH_BRANCH"
  } > /mnt/root/install.env
  chmod 600 /mnt/root/install.env

  # Közös függvénykönyvtár és a bluelight-apps (utólagos telepítő/eltávolító) a célrendszerbe
  mkdir -p /mnt/usr/local/lib/bluelight /mnt/usr/local/bin /mnt/usr/share/applications
  cat > /mnt/usr/local/lib/bluelight/lib.sh <<'BLLIB'
#!/usr/bin/env bash
# Bluelight közös függvények: a telepítő (chroot) és a bluelight-apps is ezt használja.
# A hívó definiálja: say(), warn(), has(); és az I_USER változót (a cél felhasználó).
: "${I_GH_USER:=pbalee}"
: "${I_SC_URL:=https://github.com/bherbruck/solidcraft/releases/latest/download}"
export GIT_HTTP_LOW_SPEED_LIMIT=1000 GIT_HTTP_LOW_SPEED_TIME=60

# Ideiglenes építő felhasználó az AUR-hoz (home-ja nem a /home alatt van, a meglévő /home védelme miatt)
builder_up() {
  BUILDER_PRE=0
  if id builder >/dev/null 2>&1; then
    # Meglévő építő: ha a sudo-szabálya megvan, békén hagyjuk; ha csak maradványa (megmaradt felhasználó), újra felvesszük a szabályt
    [[ -f /etc/sudoers.d/99-builder ]] && { BUILDER_PRE=1; return 0; }
  else
    useradd -m -d /var/tmp/builder -s /bin/bash builder
  fi
  echo 'builder ALL=(ALL) NOPASSWD: ALL' > /etc/sudoers.d/99-builder
  chmod 440 /etc/sudoers.d/99-builder
  # Nincs -debug csomag és forrásmásolás a hibakereséshez (felesleges, és nagy csomagoknál percekig tart)
  printf 'OPTIONS=("${OPTIONS[@]/#debug/!debug}")\n' > /var/tmp/builder/.makepkg.conf
  chown builder:builder /var/tmp/builder/.makepkg.conf
}
builder_down() {
  [[ ${BUILDER_PRE:-0} == 1 ]] && return 0
  # A gpg-agent/dirmngr (PGP-kulcs importálás után) a builder nevében fut tovább, és megakadályozná a userdel-t
  runuser -u builder -- gpgconf --kill all >/dev/null 2>&1
  pkill -u builder >/dev/null 2>&1; sleep 1; pkill -9 -u builder >/dev/null 2>&1
  userdel -rf builder >/dev/null 2>&1 || true
  rm -f /etc/sudoers.d/99-builder
}

# aur_install <csomag...>: ideiglenes építő felhasználóval AUR-csomagok fordítása és telepítése
aur_install() {
  (( $# )) || return 0
  local pkg AURENV='export GIT_HTTP_LOW_SPEED_LIMIT=1000 GIT_HTTP_LOW_SPEED_TIME=60;'
  say "AUR csomagok: $*"
  builder_up
  # yay: az AUR-függőségeket (pl. a ProtonUp-Qt python-moduljait) is automatikusan feloldja
  if ! command -v yay >/dev/null 2>&1; then
    runuser -l builder -c "$AURENV rm -rf /tmp/yay-bin && cd /tmp && timeout 180 git clone https://aur.archlinux.org/yay-bin.git && cd yay-bin && makepkg -si --noconfirm" \
      || warn "A yay telepítése nem sikerült."
  fi
  for pkg in "$@"; do
    say "AUR: $pkg"
    if command -v yay >/dev/null 2>&1; then
      # Átmeneti hálózati/GitHub (503) hibáknál többször, szünettel próbálkozunk; a figyelmeztetés csak akkor jön, ha a csomag végül sincs fent
      local try ok=0
      for try in 1 2 3; do
        runuser -l builder -c "$AURENV timeout 5400 yay -S --noconfirm --needed --answerdiff None --answerclean None --answeredit None --answerupgrade None --removemake $pkg" && { ok=1; break; }
        pacman -Q "$pkg" >/dev/null 2>&1 && { ok=1; break; }
        (( try < 3 )) && { echo "  (újrapróbálom 20 mp múlva: $pkg, $try/3)"; sleep 20; }
      done
      (( ok )) || pacman -Q "$pkg" >/dev/null 2>&1 || warn "AUR-csomag nem települt: $pkg"
    else
      runuser -l builder -c "$AURENV rm -rf /tmp/$pkg && cd /tmp && timeout 180 git clone https://aur.archlinux.org/$pkg.git && cd $pkg && makepkg -si --noconfirm" || warn "AUR-csomag nem települt: $pkg"
    fi
  done
  builder_down
}

# wxscreensaver: a saját GitHub-tárolóból, makepkg-gal (PKGBUILD)
install_wxscreensaver() {
  local AURENV='export GIT_HTTP_LOW_SPEED_LIMIT=1000 GIT_HTTP_LOW_SPEED_TIME=60;'
  say "wxscreensaver (GitHub, makepkg)"
  # GNOME-on kívül a swayidle kell az inaktivitás-figyeléshez
  pacman -Q gnome-shell >/dev/null 2>&1 || pacman -S --needed --noconfirm swayidle >/dev/null 2>&1
  builder_up
  runuser -l builder -c "$AURENV rm -rf /tmp/wxscreensaver && cd /tmp && timeout 180 git clone --depth 1 https://github.com/${I_GH_USER}/wxscreensaver.git && cd wxscreensaver && makepkg -si --noconfirm" \
    || warn "A wxscreensaver telepítése nem sikerült."
  builder_down
}

# Godot Android-exporthoz: SDK-csomagok (platform, build-tools, NDK, CMake), licencek, debug keystore, szerkesztő-beállítások
godot_android_setup() {
  local h="/home/$I_USER" jdk=/usr/lib/jvm/java-17-openjdk sdk=/opt/android-sdk sm v f ks
  sm=$sdk/cmdline-tools/latest/bin/sdkmanager
  has devtools || has androidsdk || return 0
  say "Godot: Android SDK / Java beállítás"
  printf 'export ANDROID_HOME=%s\nexport ANDROID_SDK_ROOT=%s\n' "$sdk" "$sdk" > /etc/profile.d/android-sdk.sh
  if [[ -x $sm ]]; then
    yes | JAVA_HOME=$jdk timeout 300 "$sm" --sdk_root="$sdk" --licenses >/dev/null 2>&1
    echo "  (Android SDK-csomagok letöltése – az NDK nagy, percekig tarthat)"
    JAVA_HOME=$jdk timeout 3600 "$sm" --sdk_root="$sdk" "platforms;android-35" "build-tools;35.0.1" "build-tools;34.0.0" \
        "cmake;3.10.2.4988404" "ndk;28.1.13356709" "platform-tools" 2>&1 | tr '\r' '\n' | awk '!/^\[=/ || NR%20==0'
    (( PIPESTATUS[0] == 0 )) || warn "Az Android SDK-csomagok egy része nem települt (sdkmanager)."
  else
    warn "Az sdkmanager nem található – az Android SDK-csomagokat kézzel kell telepíteni."
  fi
  if getent group sdkusers >/dev/null; then
    chgrp -R sdkusers "$sdk" 2>/dev/null; chmod -R g+w "$sdk" 2>/dev/null
    usermod -aG sdkusers "$I_USER" 2>/dev/null
  fi
  ks="$h/.local/share/godot/keystores/debug.keystore"
  if [[ ! -e $ks ]]; then
    mkdir -p "$(dirname "$ks")"
    if "$jdk/bin/keytool" -keyalg RSA -genkeypair -alias androiddebugkey -keypass android -keystore "$ks" \
         -storepass android -dname "CN=Android Debug,O=Android,C=US" -validity 9999 -deststoretype pkcs12 \
         >>/var/log/arch-install-godot.log 2>&1; then
      chown -R "$I_USER:$I_USER" "$h/.local/share/godot" 2>/dev/null
    else
      warn "A Godot debug keystore létrehozása nem sikerült (részletek: /var/log/arch-install-godot.log)."
    fi
  fi
  mkdir -p "$h/.config/godot"
  for v in 4 4.3 4.4 4.5 4.6; do
    f="$h/.config/godot/editor_settings-$v.tres"
    [[ -e $f ]] && continue
    cat > "$f" <<GEOF
[gd_resource type="EditorSettings" format=3]

[resource]
export/android/java_sdk_path = "$jdk"
export/android/android_sdk_path = "$sdk"
export/android/debug_keystore = "$ks"
export/android/debug_keystore_user = "androiddebugkey"
export/android/debug_keystore_pass = "android"
GEOF
  done
  chown -R "$I_USER:$I_USER" "$h/.config/godot" "$h/.local/share/godot" 2>/dev/null
  return 0
}

# Terep2 (Godot, Linux): a Google Drive-ról -> /opt/terep2. Ha a letöltött mappában nincsenek meg az eredeti
# adatfájlok (.PCX), azokat a GitHub-repóból pótolja (a Godot-változat az exe mellől olvassa őket).
install_terep2() {
  local gid=11q6sYZ39WIHwkniY0DPoelaIKVqbR13L tmp bin
  local url="https://github.com/${I_GH_USER}/Terep2/archive/refs/heads/main.tar.gz"
  say "Terep2"
  tmp=$(mktemp -d)
  if pacman -S --needed --noconfirm python-pip >/dev/null 2>&1 \
     && python -m venv "$tmp/venv" && timeout 300 "$tmp/venv/bin/pip" -q install gdown >/dev/null 2>&1 \
     && timeout 900 "$tmp/venv/bin/gdown" --folder "https://drive.google.com/drive/folders/$gid" -O "$tmp/gd" >/dev/null 2>&1; then
    bin=$(find "$tmp/gd" -type f -name '*.x86_64' | sort -V | tail -n1)   # több verzió esetén a legmagasabb verziószámú
    if [[ -n $bin ]]; then
      mkdir -p /opt/terep2
      cp -rf "$(dirname "$bin")/." /opt/terep2/
      bin=/opt/terep2/$(basename "$bin")
      chmod +x "$bin" /opt/terep2/*.sh 2>/dev/null
      local sh; sh=$(find /opt/terep2 -maxdepth 1 -type f -name '*.sh' | sort -V | tail -n1)
      [[ -n $sh ]] && bin=$sh   # a legfrissebb .sh indító, ha van ilyen
      if [[ -z $(find /opt/terep2 -maxdepth 1 -iname '*.pcx' | head -n1) ]] \
         && curl -fsSL -o "$tmp/t.tgz" "$url"; then
        tar -xzf "$tmp/t.tgz" -C /opt/terep2 --strip-components=2 --skip-old-files --wildcards '*/terep2/*' \
          || warn "Az eredeti Terep2 adatfájlok pótlása nem sikerült."
      fi
      local runner=''; [[ $bin == *.sh ]] && runner='bash '
      cat > /usr/share/applications/terep2.desktop <<TEOF
[Desktop Entry]
Type=Application
Name=Terep2
Comment=Terepjáró
Exec=sh -c 'cd /opt/terep2 && exec $runner"$bin"'
Icon=applications-games
Terminal=false
Categories=Game;
TEOF
      say "Terep2 (Godot, Linux) telepítve"
    else
      warn "A Drive-mappában nincs .x86_64 fájl."
    fi
  else
    warn "A Terep2 nem tölthető le a Google Drive-ról (megosztás: 'bárki, akinek megvan a link')."
  fi
  chmod -R a+rX /opt/terep2 2>/dev/null
  rm -rf "$tmp"
}

# SolidCraft: GitHub release AppImage, SHA256 ellenőrzéssel
install_solidcraft() {
  local base=$I_SC_URL app=/opt/solidcraft/solidcraft.AppImage sums=/tmp/solidcraft.sums h
  say "SolidCraft telepítése (AppImage)"
  mkdir -p /opt/solidcraft
  if ! curl -fsSL -o "$app" "$base/solidcraft-linux-x86_64.AppImage"; then
    warn "A SolidCraft letöltése nem sikerült."; rm -f "$app"; return 0
  fi
  if curl -fsSL -o "$sums" "$base/SHA256SUMS.txt"; then
    h=$(sha256sum "$app" | cut -d' ' -f1)
    if ! grep -q "$h" "$sums"; then
      warn "A SolidCraft ellenőrzőösszege NEM egyezik, nem telepítem."; rm -f "$app" "$sums"; return 0
    fi
  else
    warn "Az ellenőrzőösszeg-fájl nem érhető el, ellenőrzés nélkül telepítem."
  fi
  rm -f "$sums"
  chmod 755 "$app"
  ln -sf "$app" /usr/local/bin/solidcraft
  cat > /usr/share/applications/solidcraft.desktop <<EOF
[Desktop Entry]
Type=Application
Name=SolidCraft
Comment=Parametrikus 3D CAD
Exec=$app %F
Icon=applications-engineering
Terminal=false
Categories=Graphics;Engineering;
EOF
}
# KVM/libvirt beállítása (chrootban és élő rendszeren is): csoport, szolgáltatás, NAT hálózat, tűzfal-szabályok, VM-mappa, bluelight-vm szkript
setup_kvm() {
  local live=0 h="/home/$I_USER" vmdir
  [[ -d /run/systemd/system ]] && live=1
  say "KVM/libvirt beállítása"
  getent group libvirt >/dev/null && usermod -aG libvirt "$I_USER" 2>/dev/null || warn "A libvirt csoport hozzáadása nem sikerült."
  systemctl enable libvirtd.service >/dev/null 2>&1 || warn "A libvirtd szolgáltatás engedélyezése nem sikerült."
  mkdir -p /etc/libvirt/qemu/networks/autostart
  [[ -f /etc/libvirt/qemu/networks/default.xml ]] && ln -sf ../default.xml /etc/libvirt/qemu/networks/autostart/default.xml
  mkdir -p "$h/.config/libvirt"
  printf 'uri_default = "qemu:///system"\n' > "$h/.config/libvirt/libvirt.conf"
  chown -R "$I_USER:$I_USER" "$h/.config/libvirt" 2>/dev/null
  # ufw: a virbr0 hálózat (DHCP/DNS a gépeknek, továbbítás az internetre) ne legyen letiltva
  if [[ -f /etc/ufw/user.rules ]] && ! grep -q virbr0 /etc/ufw/user.rules; then
    sed -i '/^### END RULES ###/i -A ufw-user-input -i virbr0 -j ACCEPT\n-A ufw-user-forward -i virbr0 -j ACCEPT\n-A ufw-user-forward -o virbr0 -j ACCEPT' /etc/ufw/user.rules
    (( live )) && ufw reload >/dev/null 2>&1
  fi
  if [[ -d /Games ]]; then vmdir=/Games/Virtual/QEMU; else vmdir="$h/VMs"; fi
  mkdir -p "$vmdir" && chown "$I_USER:$I_USER" "$vmdir" "$(dirname "$vmdir")" 2>/dev/null; chmod 755 "$vmdir"
  cat > /usr/local/bin/bluelight-vm <<'VMEOF'
#!/usr/bin/env bash
# bluelight-vm [név] [ISO-fájl]  –  Arch tesztgép: UEFI, 8 GB RAM, 6 vCPU, 80 GB virtio lemez, 3D gyorsítás, NAT internet
set -euo pipefail
NAME=${1:-arch-teszt}; ISO=${2:-}
RAM=8192; CPUS=6; DISK=80; POOL=games-qemu
export LIBVIRT_DEFAULT_URI=qemu:///system
if [[ -d /Games ]]; then DIR=/Games/Virtual/QEMU; else DIR=$HOME/VMs; fi
mkdir -p "$DIR"
id -nG | grep -qw libvirt || { echo "Nem vagy a libvirt csoportban: jelentkezz ki és be, majd próbáld újra."; exit 1; }
systemctl is-active --quiet libvirtd || sudo systemctl start libvirtd
virsh net-info default 2>/dev/null | grep -q 'Active:.*yes' || virsh net-start default
virsh pool-info "$POOL" >/dev/null 2>&1 || { virsh pool-define-as "$POOL" dir --target "$DIR"; virsh pool-autostart "$POOL"; }
virsh pool-info "$POOL" | grep -q 'State:.*running' || virsh pool-start "$POOL"
virsh dominfo "$NAME" >/dev/null 2>&1 && { echo "Már van '$NAME' nevű gép: virsh undefine $NAME --nvram --remove-all-storage"; exit 1; }
if [[ -z $ISO ]]; then
  ISO=$DIR/archlinux-x86_64.iso
  [[ -s $ISO ]] || { echo "Arch ISO letöltése..."; curl -fL --retry 3 -o "$ISO" https://geo.mirror.pkgbuild.com/iso/latest/archlinux-x86_64.iso; }
fi
chmod 644 "$ISO"
OSI=archlinux; osinfo-query os short-id=$OSI >/dev/null 2>&1 || OSI=linux2022
virt-install --name "$NAME" --memory "$RAM" --vcpus "$CPUS" --cpu host-passthrough \
  --osinfo "$OSI" \
  --boot uefi,firmware.feature0.name=enrolled-keys,firmware.feature0.enabled=no,firmware.feature1.name=secure-boot,firmware.feature1.enabled=no \
  --disk pool=$POOL,size=$DISK,format=qcow2,bus=virtio \
  --cdrom "$ISO" --network network=default,model=virtio \
  --graphics spice,listen=none,gl.enable=yes --video virtio,accel3d=yes \
  --sound ich9 --channel spicevmc --noautoconsole
echo "Kész: '$NAME' elindult. Megnyitás: virt-manager --connect qemu:///system --show-domain-console $NAME"
(virt-manager --connect qemu:///system --show-domain-console "$NAME" >/dev/null 2>&1 &) || true
VMEOF
  chmod 755 /usr/local/bin/bluelight-vm
}

# Nyomtató (HP LaserJet M1005 MFP és más HP-k): CUPS szolgáltatás, csoportok, beállító parancs és első belépéskori kérdés
hplip_state_sync() {   # a plugin-állapot verziója egyezzen a hplip-pel (az AUR-plugin lemaradhat; különben a hp-setup letölteni próbálja és megakad)
  local hv; hv=$(pacman -Q hplip 2>/dev/null | sed -E 's/^hplip ([0-9]+:)?([^-]+)-.*/\2/')
  [[ -n $hv && -f /var/lib/hp/hplip.state ]] &&  sed -i "s/^version *=.*/version = $hv/" /var/lib/hp/hplip.state
}
setup_printer() {
  local p_live=0 g h="/home/$I_USER"
  [[ -d /run/systemd/system ]] && p_live=1
  say "Nyomtató beállítása (CUPS + HPLIP)"
  for g in lp scanner; do getent group "$g" >/dev/null && usermod -aG "$g" "$I_USER" 2>/dev/null; done
  if (( p_live )); then systemctl enable --now cups.service >/dev/null 2>&1 || warn "A CUPS szolgáltatás indítása nem sikerült."
  else systemctl enable cups.service >/dev/null 2>&1 || warn "A CUPS szolgáltatás engedélyezése nem sikerült."; fi
  cat > /usr/local/bin/bluelight-printer <<'PRNEOF'
#!/usr/bin/env bash
# HP nyomtató beállítása (hp-setup). Terminálon kívül magát egy terminálban indítja újra.
if [[ ! -t 0 ]]; then
  for t in xfce4-terminal konsole kgx gnome-terminal; do
    command -v "$t" >/dev/null || continue
    case $t in xfce4-terminal) exec "$t" -x "$0" ;; konsole) exec "$t" -e "$0" ;; *) exec "$t" -- "$0" ;; esac
  done
  exit 1
fi
AUTO="$HOME/.config/autostart/bluelight-printer-first.desktop"
echo "HP nyomtató beállítása. Csatlakoztasd a nyomtatót USB-n, és kapcsold be."
read -rp "Enter = folytatás, n = kihagyás: " a
[[ $a == n ]] && { rm -f "$AUTO"; exit 0; }
systemctl is-active --quiet cups || sudo systemctl enable --now cups.service
# A plugin-állapot verziója egyezzen a hplip-pel (az AUR-plugin lemaradhat; különben a hp-setup letölteni próbálja és megakad)
hv=$(pacman -Q hplip 2>/dev/null | sed -E 's/^hplip ([0-9]+:)?([^-]+)-.*/\2/')
[[ -n $hv && -f /var/lib/hp/hplip.state ]] && sudo sed -i "s/^version *=.*/version = $hv/" /var/lib/hp/hplip.state
if sudo hp-setup -i; then rm -f "$AUTO"; fi
read -rp "Enter a kilépéshez..." _
PRNEOF
  hplip_state_sync
  chmod 755 /usr/local/bin/bluelight-printer
  printf '[Desktop Entry]\nType=Application\nName=Nyomtató beállítása (HP)\nExec=/usr/local/bin/bluelight-printer\nIcon=printer\nCategories=Settings;HardwareSettings;\n' > /usr/share/applications/bluelight-printer.desktop
  if (( ! p_live )); then
    mkdir -p "$h/.config/autostart"
    printf '[Desktop Entry]\nType=Application\nName=Nyomtató beállítása (első belépés)\nExec=/usr/local/bin/bluelight-printer\n' > "$h/.config/autostart/bluelight-printer-first.desktop"
    chown -R "$I_USER:$I_USER" "$h/.config/autostart" 2>/dev/null
  fi
}

BLLIB
  cat > /mnt/usr/local/bin/bluelight-apps <<'BLAPPS'
#!/usr/bin/env bash
# bluelight-apps – alkalmazások utólagos telepítése és eltávolítása pipálós listával
#   bluelight-apps                terminálos (dialog) pipálós lista; magától kér sudo jelszót
#   bluelight-apps --list         az elemek és állapotuk kiírása
#   bluelight-apps --grub         GRUB téma váltása (blackice / bunnyram / nincs); a listában a "GRUB téma" gomb is ezt nyitja
#   bluelight-apps --apply --user NÉV --install "id id" --remove "id id"   (root; ezt hívja a program)
set -u
LIB=/usr/local/lib/bluelight/lib.sh
[[ -r $LIB ]] || { echo "Hiányzik: $LIB" >&2; exit 1; }

SELECTED=""
has()  { tr " " "\n" <<<"$SELECTED" | grep -qx -- "$1"; }
say()  { printf '\n\e[1;36m  -> %s\e[0m\n' "$*"; }
warn() { printf '\e[1;33m  [!] %s\e[0m\n' "$*"; }
DRY=${BLUELIGHT_DRY:-0}
GH_USER=${I_GH_USER:-pbalee}; GH_REPO=${I_GH_REPO:-arch-install}; GH_BRANCH=${I_GH_BRANCH:-main}
run()  { if [[ $DRY == 1 ]]; then echo "DRY: $*"; else "$@"; fi; }
I_USER=${SUDO_USER:-${USER:-root}}
# shellcheck disable=SC1090
source "$LIB"

# Elemek (a megjelenítés sorrendje)
IDS=(libreoffice gaming printer kvm vbox chrome brave rustdesk media video freecad solidcraft godot androidsdk ollama flatpak wxscreensaver terep2)

# def <id>  ->  LABEL, PAC (pacman), AUR (AUR), CHECK (csomagnév vagy /útvonal), POST (telepítés után), UNPOST (eltávolítás előtt)
def() {
  LABEL=""; PAC=(); AUR=(); CHECK=""; POST=""; UNPOST=""
  case $1 in
    libreoffice) LABEL="LibreOffice (magyar nyelvi csomagokkal)"
      PAC=(libreoffice-fresh libreoffice-fresh-hu); CHECK=libreoffice-fresh ;;
    gaming) LABEL="Játék: Steam, Lutris, Wine, GameMode, ProtonUp-Qt"
      PAC=(steam lutris gamemode lib32-gamemode gamescope mangohud wine wine-gecko wine-mono
           lib32-freetype2 lib32-gnutls lib32-libglvnd lib32-vulkan-icd-loader)
      AUR=(python-inputs protonup-qt); CHECK=steam ;;
    vbox) LABEL="VirtualBox (host + dkms)"
      PAC=(linux-headers virtualbox virtualbox-host-dkms); CHECK=virtualbox; POST=post_vbox ;;
    printer) LABEL="Nyomtató: HP LaserJet M1005 MFP (CUPS + HPLIP)"
      PAC=(cups hplip system-config-printer sane simple-scan); AUR=(hplip-plugin); CHECK=hplip; POST=setup_printer ;;
    kvm) LABEL="Virtuális gépek: QEMU/KVM + virt-manager (libvirt)"
      PAC=(qemu-desktop libvirt edk2-ovmf virt-manager virt-install dnsmasq libosinfo swtpm); CHECK=virt-manager; POST=setup_kvm ;;
    chrome) LABEL="Google Chrome (AUR)"; AUR=(google-chrome); CHECK=google-chrome ;;
    brave) LABEL="Brave böngésző (AUR)"; AUR=(brave-bin); CHECK=brave-bin ;;
    rustdesk) LABEL="RustDesk távoli asztal (AUR) + szolgáltatás"
      AUR=(rustdesk-bin); CHECK=rustdesk-bin; POST=post_rustdesk; UNPOST=unpost_rustdesk ;;
    media) LABEL="Média: yt-dlp, ffmpeg, GStreamer kodekek, Drawing"
      PAC=(yt-dlp ffmpeg gst-libav gst-plugins-bad gst-plugins-ugly gst-thumbnailers drawing); CHECK=drawing ;;
    video) LABEL="Videó: Kdenlive, Shotcut, OBS, LosslessCut, Screenkey"
      PAC=(kdenlive shotcut obs-studio screenkey); AUR=(losslesscut-bin); CHECK=kdenlive ;;
    freecad) LABEL="CAD: FreeCAD"; PAC=(freecad); CHECK=freecad ;;
    solidcraft) LABEL="SolidCraft CAD (GitHub AppImage)"
      PAC=(fuse2 fuse3); CHECK=/opt/solidcraft/solidcraft.AppImage; POST=install_solidcraft; UNPOST=unpost_solidcraft ;;
    godot) LABEL="Godot (standard + Mono)"
      PAC=(godot godot-mono); CHECK=godot ;;
    androidsdk) LABEL="Android SDK/NDK + Java 17 + adb (Godot exporthoz, kész beállítással)"
      PAC=(jdk17-openjdk android-tools)
      AUR=(android-sdk android-sdk-platform-tools android-sdk-build-tools android-sdk-cmdline-tools-latest)
      CHECK=android-sdk; POST=godot_android_setup; UNPOST=unpost_devtools ;;
    ollama) LABEL="Ollama (helyi AI; NVIDIA-nál CUDA – nagy letöltés)"
      PAC=(ollama); pacman -Q nvidia-utils >/dev/null 2>&1 && PAC+=(ollama-cuda); CHECK=ollama ;;
    flatpak) LABEL="Flatpak + Flathub"; PAC=(flatpak); CHECK=flatpak; POST=post_flatpak ;;
    wxscreensaver) LABEL="wxscreensaver (Wayland képernyőkímélő, saját GitHub)"
      CHECK=wxscreensaver; POST=install_wxscreensaver ;;
    terep2) LABEL="Terep2 (Godot, Linux – Google Drive-ról)"
      CHECK=/opt/terep2; POST=install_terep2; UNPOST=unpost_terep2 ;;
    *) return 1 ;;
  esac
}

post_vbox()      { run gpasswd -a "$I_USER" vboxusers; say "VirtualBox: a vboxusers csoport csak újra bejelentkezés után él."; }
post_rustdesk()  { run systemctl enable --now rustdesk || warn "A rustdesk szolgáltatás indítása nem sikerült."; }
unpost_rustdesk(){ run systemctl disable --now rustdesk 2>/dev/null; }
post_flatpak()   { run flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo; }
unpost_solidcraft() { run rm -rf /opt/solidcraft /usr/local/bin/solidcraft /usr/share/applications/solidcraft.desktop; }
unpost_terep2()  { run rm -rf /opt/terep2 /usr/share/applications/terep2.desktop; }
unpost_devtools(){ run rm -f /etc/profile.d/android-sdk.sh; }

is_installed() {
  def "$1" || return 1
  if [[ $CHECK == /* ]]; then [[ -e $CHECK ]]; else pacman -Qq "$CHECK" >/dev/null 2>&1; fi
}

# ---------- gyökér-munkamenet: telepítés / eltávolítás ----------
apply() {
  local id p inst=() rem=() keep='linux-headers ffmpeg dosfstools'
  SELECTED="$INSTALL"          # a lib has() függvénye ezt nézi (pl. devtools)
  for id in $INSTALL; do
    def "$id" || continue
    say "Telepítés: $LABEL"
    (( ${#PAC[@]} )) && { run pacman -S --needed --noconfirm "${PAC[@]}" || warn "Nem települt minden csomag: $LABEL"; }
    (( ${#AUR[@]} )) && run aur_install "${AUR[@]}"
    [[ -n $POST ]] && "$POST"
  done
  for id in $REMOVE; do
    def "$id" || continue
    say "Eltávolítás: $LABEL"
    [[ -n $UNPOST ]] && "$UNPOST"
    rem=()
    for p in "${AUR[@]}" "${PAC[@]}"; do
      [[ " $keep " == *" $p "* ]] && continue
      pacman -Qq "$p" >/dev/null 2>&1 && rem+=("$p")
    done
    # wxscreensaver: csomagként települt
    [[ $id == wxscreensaver ]] && pacman -Qq wxscreensaver >/dev/null 2>&1 && rem+=(wxscreensaver)
    if (( ${#rem[@]} )); then
      run pacman -Rns --noconfirm "${rem[@]}" 2>/dev/null || {
        for p in "${rem[@]}"; do run pacman -Rns --noconfirm "$p" >/dev/null 2>&1 || warn "Nem távolítható el (más csomag igényli): $p"; done; }
    fi
    [[ $id == androidsdk ]] && run rm -rf /opt/android-sdk
  done
  say "Kész."
}

# ---------- felhasználói felület ----------
ui_checklist() {   # stdout: kijelölt azonosítók; a kilépési kód nem 0, ha mégse
  local id rows=() out
  for id in "${IDS[@]}"; do
    def "$id"
    if is_installed "$id"; then rows+=("$id" "$LABEL" on); else rows+=("$id" "$LABEL" off); fi
  done
  while :; do
    out=$(dialog --stdout --separate-output --title "Bluelight alkalmazások" --extra-button --extra-label "GRUB téma" \
          --checklist "Szóköz = kijelölés (pipa: telepítve lesz, pipa nélkül: eltávolítjuk), Enter = alkalmaz" 0 0 0 "${rows[@]}")
    case $? in
      0) break ;;
      3) grub_ui >&2 ;;   # a "GRUB téma" gomb: témaváltás, utána vissza a listához
      *) return 1 ;;
    esac
  done
  tr '\n' ' ' <<<"$out"
}

# ---------- GRUB téma váltása ----------
grub_current() {
  local t; t=$(sed -n 's|^GRUB_THEME="\?\([^"]*\)"\?$|\1|p' /etc/default/grub 2>/dev/null | tail -1)
  [[ -n $t ]] && basename "$(dirname "$t")" || echo none
}
grub_ui() {
  local cur choice
  cur=$(grub_current)
  choice=$(dialog --stdout --title "GRUB téma" --radiolist "Melyik téma legyen a rendszerindító menün? (Enter = alkalmaz)" 0 0 0 \
      blackice "Blackice (neon HUD, Arch-chan)"        "$([[ $cur == blackice ]] && echo on || echo off)" \
      bunnyram "Bunnyram (szerverszobás háttér)"       "$([[ $cur == bunnyram ]] && echo on || echo off)" \
      none     "Nincs téma (alap GRUB)"                "$([[ $cur == none ]] && echo on || echo off)") || return 0
  [[ $choice == "$cur" ]] && return 0
  clear
  local runner=(); (( EUID == 0 )) || runner=(sudo)
  "${runner[@]}" /usr/local/bin/bluelight-apps --grub-apply "$choice"
  echo; read -rp "Enter a folytatáshoz..." _
}
# root: a téma letöltése a GitHub-repóból és a GRUB újraírása
grub_apply() {
  local name=$1 grub_dir=/boot/grub tmp ex
  [[ -f /etc/default/grub ]] || { echo "Nincs /etc/default/grub." >&2; return 1; }
  setv() { if grep -q "^#\?$1=" /etc/default/grub; then sed -i "s|^#\?$1=.*|$1=$2|" /etc/default/grub; else echo "$1=$2" >> /etc/default/grub; fi; }
  if [[ $name == none ]]; then
    sed -i 's|^GRUB_THEME=|#GRUB_THEME=|' /etc/default/grub
  else
    tmp=$(mktemp -d); ex="$tmp/${GH_REPO}-${GH_BRANCH}"
    say "GRUB téma ($name) letöltése"
    if ! { curl -fsSL -o "$tmp/r.tar.gz" "https://github.com/${GH_USER}/${GH_REPO}/archive/refs/heads/${GH_BRANCH}.tar.gz" && tar -xzf "$tmp/r.tar.gz" -C "$tmp"; } \
       || [[ ! -f $ex/$name/theme.txt ]]; then
      warn "A téma letöltése nem sikerült, a GRUB beállításához nem nyúltam."; rm -rf "$tmp"; return 1
    fi
    mkdir -p "$grub_dir/themes"; rm -rf "$grub_dir/themes/$name"; cp -r "$ex/$name" "$grub_dir/themes/$name"; rm -rf "$tmp"
    setv GRUB_THEME "\"$grub_dir/themes/$name/theme.txt\""
    setv GRUB_GFXMODE '"1920x1080,auto"'
    setv GRUB_GFXPAYLOAD_LINUX keep
    sed -i -E 's|^(GRUB_TERMINAL(_OUTPUT)?=.*console.*)|#\1|' /etc/default/grub
  fi
  say "GRUB beállítások újraírása"
  grub-mkconfig -o "$grub_dir/grub.cfg" 2>&1 | tail -n 5 && echo "Kész: a változás a következő újraindításkor látszik."
}

main_ui() {
  local sel id want_inst=() want_rem=() msg LOGF="$HOME/.cache/bluelight-apps.log"
  mkdir -p "$HOME/.cache"; : > "$LOGF"
  sel=$(ui_checklist) || exit 0
  printf 'kijelölve: %s\n' "$sel" >> "$LOGF"
  for id in "${IDS[@]}"; do
    if grep -qw -- "$id" <<<"$sel"; then is_installed "$id" || want_inst+=("$id")
    else is_installed "$id" && want_rem+=("$id"); fi
  done
  if (( ! ${#want_inst[@]} && ! ${#want_rem[@]} )); then
    echo "Nincs változtatás."; read -rp "Enter a kilépéshez..." _; exit 0
  fi
  msg="Telepítés: ${want_inst[*]:-—}\nEltávolítás: ${want_rem[*]:-—}\n\nFolytassuk?"
  dialog --yesno "$(printf "$msg")" 12 60 || exit 0
  clear
  printf 'telepítés: %s | eltávolítás: %s\n' "${want_inst[*]}" "${want_rem[*]}" >> "$LOGF"
  local runner=()
  (( EUID == 0 )) || runner=(sudo)
  "${runner[@]}" /usr/local/bin/bluelight-apps --apply --user "${SUDO_USER:-$USER}" \
      --install "${want_inst[*]}" --remove "${want_rem[*]}" 2>&1 | tee -a "$LOGF"
  echo; echo "Kész. (Napló: $LOGF)"
  read -rp "Enter a kilépéshez..." _
}

case ${1:-} in
  --list)
    for id in "${IDS[@]}"; do def "$id"; printf '%-14s %-10s %s\n' "$id" "$(is_installed "$id" && echo telepítve || echo -)" "$LABEL"; done ;;
  --grub) grub_ui ;;
  --grub-apply)
    (( EUID == 0 )) || { echo "Root jog kell (pkexec/sudo)." >&2; exit 1; }
    grub_apply "${2:-}" ;;
  --apply)
    shift; INSTALL=""; REMOVE=""
    while (( $# )); do
      case $1 in --user) I_USER=$2; shift ;; --install) INSTALL=$2; shift ;; --remove) REMOVE=$2; shift ;; esac
      shift
    done
    export I_USER
    (( EUID == 0 )) || { echo "Root jog kell (pkexec/sudo)." >&2; exit 1; }
    apply ;;
  *) main_ui ;;
esac
BLAPPS
  chmod 755 /mnt/usr/local/bin/bluelight-apps
  cat > /mnt/usr/share/applications/bluelight-apps.desktop <<'BLDESK'
[Desktop Entry]
Type=Application
Name=Bluelight alkalmazások
Comment=Alkalmazások telepítése és eltávolítása (pipálós lista)
Exec=bluelight-apps
Terminal=true
Icon=system-software-install
Categories=System;Settings;PackageManager;
BLDESK
  cat > /mnt/usr/share/applications/bluelight-grub.desktop <<'BLDESK2'
[Desktop Entry]
Type=Application
Name=GRUB téma váltása
Comment=Rendszerindító menü téma: Blackice / Bunnyram / nincs
Exec=bluelight-apps --grub
Terminal=true
Icon=preferences-desktop-theme
Categories=System;Settings;
BLDESK2

  cat > /mnt/root/chroot-setup.sh <<'CHROOT'
#!/usr/bin/env bash
set -u
source /root/install.env
export GIT_HTTP_LOW_SPEED_LIMIT=1000 GIT_HTTP_LOW_SPEED_TIME=60   # 60 mp-nél tovább tartó leállt letöltés megszakad
has() { grep -qx "$1" <<<"$I_EXTRAS"; }
need_aur() { return 0; }   # az aur_build üres listánál nem csinál semmit
case ${I_DARK:-none} in
  arc)     GTK_THEME=Arc-Dark;      WM_THEME=Arc-Dark;      KV_THEME=KvArcDark ;;
  materia) GTK_THEME=Materia-dark;  WM_THEME=Materia-dark;  KV_THEME=MateriaDark ;;
  *)       GTK_THEME="";            WM_THEME="";            KV_THEME="" ;;
esac
ICON_THEME=Papirus-Dark
pbar() {
  [[ -n ${PROG_ROWS:-} ]] || return 0
  local p=$1 lab=${2:-} w f
  (( p > 100 )) && p=100
  w=$(( PROG_COLS - 9 )); f=$(( w * p / 100 ))
  printf '\e7\e[%d;1H\e[0;97;44m %3d%% \e[0m\e[42m%*s\e[44m%*s\e[0m\e[%d;8H\e[1;97m%s\e[0m\e8' \
    "$PROG_ROWS" "$p" "$f" "" "$(( w - f ))" "" "$PROG_ROWS" "${lab:0:$(( w - 2 ))}" 2>/dev/null
}
prog_tick() {
  [[ -n ${PROG_ROWS:-} ]] || return 0
  local n; n=$(( $(cat /tmp/.pn 2>/dev/null || echo 0) + 1 )); echo "$n" > /tmp/.pn
  pbar $(( PROG_BASE + PROG_RANGE * n / (n + PROG_K) )) "$1"
}
say()  { printf '\n\e[1;36m  -> %s\e[0m\n' "$*"; prog_tick "$*"; }
warn() { printf '\e[1;33m  [!] %s\e[0m\n' "$*"; printf '%s\n' "$*" >> /var/log/arch-install-warnings.txt; }
export I_USER
source /usr/local/lib/bluelight/lib.sh

ALIASES=$(cat <<'ALIASBLOCK'
# --- pbalee aliasok ---
alias cl='clear'
alias e='exit'
alias sr='sudo reboot'
alias in='sudo pacman -S '
alias rem='arch-clean'
alias u='arch-update'
alias ll='ls -lah --color=auto'
alias ls='ls --color=auto'
alias grep='grep --color=auto'
if command -v yay >/dev/null 2>&1; then alias y='yay -Syu'; else alias y='sudo pacman -Syu'; fi
# Terminálnyitáskor minimális rendszerinfó (kis logó + CPU, memória, ablakkezelő, téma, betű)
if [[ $- == *i* ]] && command -v fastfetch >/dev/null 2>&1; then fastfetch; fi
ALIASBLOCK
)
add_aliases() { grep -q 'pbalee aliasok' "$1" 2>/dev/null || printf '\n%s\n' "$ALIASES" >> "$1"; }

# Új home: mindent a felhasználóra állítunk. Meglévő home: csak amit mi hoztunk létre.
fix_home_owner() {
  local h="/home/$I_USER" want f
  want=$(id -u "$I_USER")
  if [[ $I_HOME_NEW == 1 || $(stat -c %u "$h") != "$want" ]]; then
    chown -R "$I_USER:$I_USER" "$h"
  else
    for f in .bashrc .face .xscreensaver .config/autostart .config/glava .config/xfce4 .config/audacious .config/gtk-3.0 .config/gtk-4.0 .config/Kvantum .config/kdeglobals .local/bin .local/share/audacious; do
      [[ -e $h/$f ]] && chown -R "$I_USER:$I_USER" "$h/$f"
    done
  fi
}

dl_pic() {   # dl_pic <mappa> <fájlnév> – meglévőt nem írunk felül
  local f="$1/$2"
  [[ -s $f ]] && return 0
  if curl -fsSL -o "$f" "https://raw.githubusercontent.com/${I_GH_USER}/${I_GH_REPO}/${I_GH_BRANCH}/Pictures/$2"; then
    chown "$I_USER:$I_USER" "$f"
  else
    rm -f "$f"
  fi
}

phase1() {
  say "Idő, nyelv, billentyűzet, konzol betűtípus ($I_FONT), gépnév"
  ln -sf "/usr/share/zoneinfo/$I_TZ" /etc/localtime
  hwclock --systohc
  sed -i -e 's/^#\(hu_HU.UTF-8 UTF-8\)/\1/' -e 's/^#\(en_US.UTF-8 UTF-8\)/\1/' /etc/locale.gen
  locale-gen
  echo "LANG=$I_LOCALE" > /etc/locale.conf
  
  cat > /etc/vconsole.conf <<EOF
KEYMAP=$I_KEYMAP
FONT=$I_FONT
EOF

  if [[ $I_GPU == nvidia ]] && ! grep -q 'nvidia_drm' /etc/mkinitcpio.conf; then
    sed -i -E 's/^MODULES=\((.*)\)/MODULES=(\1 nvidia nvidia_modeset nvidia_uvm nvidia_drm)/' /etc/mkinitcpio.conf
  fi
  say "initramfs újragenerálása (billentyűzetkiosztás, betűtípus)"
  mkinitcpio -P || warn "mkinitcpio figyelmeztetés."

  echo "$I_HOST" > /etc/hostname
  cat > /etc/hosts <<EOF
127.0.0.1   localhost
::1         localhost
127.0.1.1   $I_HOST.localdomain $I_HOST
EOF

  mkdir -p /etc/X11/xorg.conf.d
  cat > /etc/X11/xorg.conf.d/00-keyboard.conf <<EOF
Section "InputClass"
    Identifier "system-keyboard"
    MatchIsKeyboard "on"
    Option "XkbLayout" "$I_KEYMAP"
EndSection
EOF

  if [[ $I_DE == xfce ]] && has screensaver; then
    cat > /etc/X11/xorg.conf.d/10-no-blanking.conf <<'EOF'
# Energiagazdálkodás KI: az X szerver ne sötétítse / kapcsolja ki a képernyőt
Section "ServerFlags"
    Option "BlankTime"   "0"
    Option "StandbyTime" "0"
    Option "SuspendTime" "0"
    Option "OffTime"     "0"
EndSection
EOF
  fi

  say "USB dirty bytes és udisks2 mount opciók"
  mkdir -p /etc/sysctl.d /etc/udisks2
  cat > /etc/sysctl.d/99-usb-dirty-bytes.conf <<'EOF'
vm.dirty_background_bytes = 16777216
vm.dirty_bytes = 50331648
EOF

  cat > /etc/udisks2/mount_options.conf <<'EOF'
[defaults]
vfat_defaults=uid=$UID,gid=$GID,shortname=mixed,utf8=1,showexec,flush
exfat_defaults=uid=$UID,gid=$GID,iocharset=utf8,errors=remount-ro
EOF

  # (A korábbi udev RUN+=udisksctl szabály kimaradt: rootként csatolta volna a
  #  pendrive-okat uid=0-val. A "flush" opció így is benne van az udisks2 beállításban.)

  say "Samba (WORKGROUP) konfigurálása"
  if has samba; then
    mkdir -p /etc/samba
    cat > /etc/samba/smb.conf <<'EOF'
[global]
   workgroup = WORKGROUP
   security = user
   map to guest = Bad User
EOF
  fi

  say "Takarítószkript és aliasok"
  cat > /usr/local/bin/arch-clean <<'ARCHCLEAN'
#!/usr/bin/env bash
echo "==> Csomag-gyorsítótár takarítása (2 verzió marad)"
sudo paccache -rk2
orphans=$(pacman -Qtdq 2>/dev/null || true)
if [[ -n $orphans ]]; then
  echo "==> Árva csomagok eltávolítása"
  sudo pacman -Rns --noconfirm $orphans
fi
echo "==> Journal takarítása (7 nap marad)"
sudo journalctl --vacuum-time=7d
echo "Takarítás kész!"
ARCHCLEAN
  chmod +x /usr/local/bin/arch-clean
  cat > /usr/local/bin/arch-update <<'ARCHUPD'
#!/usr/bin/env bash
echo "==> Pacman csomagok frissítése"
sudo pacman -Syu
if command -v flatpak >/dev/null 2>&1; then
  echo "==> Flatpak csomagok frissítése"
  flatpak update -y
fi
echo "Frissítés kész!"
ARCHUPD
  chmod +x /usr/local/bin/arch-update
  add_aliases /etc/skel/.bashrc
  mkdir -p /etc/skel/.config/fastfetch
  cat > /etc/skel/.config/fastfetch/config.jsonc <<'FFEOF'
{
  "$schema": "https://github.com/fastfetch-cli/fastfetch/raw/dev/doc/json_schema.json",
  "logo": { "type": "builtin", "source": "arch_small", "padding": { "right": 2 } },
  "display": { "separator": "  ", "key": { "width": 10 } },
  "modules": [
    { "type": "title", "format": "{user-name-colored}@{host-name-colored}" },
    { "type": "cpu", "key": "CPU", "keyColor": "blue" },
    { "type": "memory", "key": "Memória", "keyColor": "blue" },
    { "type": "wm", "key": "Ablakkezelő", "keyColor": "blue" },
    { "type": "theme", "key": "Téma", "keyColor": "blue" },
    { "type": "font", "key": "Betűk", "keyColor": "blue" }
  ]
}
FFEOF
  add_aliases /root/.bashrc

  say "Felhasználó és sudo"
  echo '%wheel ALL=(ALL:ALL) ALL' > /etc/sudoers.d/10-wheel
  chmod 440 /etc/sudoers.d/10-wheel
  local groups="" g
  for g in wheel storage power input video audio optical libvirt vboxusers uucp lp scanner; do
    getent group "$g" >/dev/null && groups+="${groups:+,}$g"
  done
  # Meglévő /home esetén a régi tulajdonos UID/GID-jét használjuk, hogy a fájlok "sajátok" maradjanak
  local uid_opt=() ouid
  if [[ -d /home/$I_USER ]]; then
    ouid=$(stat -c %u "/home/$I_USER")
    if [[ $ouid =~ ^[0-9]+$ ]] && (( ouid >= 1000 )) && ! getent passwd "$ouid" >/dev/null && ! getent group "$ouid" >/dev/null; then
      groupadd -g "$ouid" "$I_USER" && uid_opt=(-u "$ouid" -g "$I_USER")
    fi
  fi
  useradd -m "${uid_opt[@]}" -G "$groups" -s /bin/bash "$I_USER" || warn "Useradd figyelmeztetés."
  cp -rn /etc/skel/. "/home/$I_USER/" 2>/dev/null
  add_aliases "/home/$I_USER/.bashrc"
  fix_home_owner

  say "Szolgáltatások engedélyezése"
  mkdir -p /etc/xdg/reflector
  cat > /etc/xdg/reflector/reflector.conf <<EOF
--save /etc/pacman.d/mirrorlist
--protocol https
--country $I_MIRRORS
--age 24
--latest 15
--sort rate
EOF
  systemctl enable NetworkManager bluetooth fstrim.timer paccache.timer systemd-timesyncd reflector.timer
  has samba && systemctl enable smb nmb
  has kvm && setup_kvm
  has printer && setup_printer
  # Tűzfal (ufw): bejövő tiltva, kimenő engedve; Samba portjai nyitva, ha be van pipálva
  if [[ -f /etc/ufw/ufw.conf ]]; then
    sed -i 's/^ENABLED=.*/ENABLED=yes/' /etc/ufw/ufw.conf
    if has samba && [[ -f /etc/ufw/user.rules ]]; then
      sed -i '/^### END RULES ###/i -A ufw-user-input -p tcp -m multiport --dports 139,445 -j ACCEPT\n-A ufw-user-input -p udp -m multiport --dports 137,138 -j ACCEPT' /etc/ufw/user.rules
    fi
    sed -i '/^### END RULES ###/i -A ufw-user-input -p tcp --dport 45682 -j ACCEPT\n-A ufw-user-input -p udp --dport 45682 -j ACCEPT' /etc/ufw/user.rules
    systemctl enable ufw || warn "Az ufw tűzfal engedélyezése nem sikerült."
  fi
  # zram: tömörített swap a memóriában (a lemezes swap mellett, magasabb prioritással)
  printf '[zram0]\nzram-size = min(ram / 2, 8192)\ncompression-algorithm = zstd\nswap-priority = 100\n' > /etc/systemd/zram-generator.conf
  printf 'vm.swappiness = 150\nvm.page-cluster = 0\n' > /etc/sysctl.d/99-zram.conf
  # NVIDIA + Wayland: altatás/ébresztés szolgáltatások (nvidia-utils adja)
  [[ $I_GPU == nvidia ]] && { systemctl enable nvidia-suspend nvidia-resume nvidia-hibernate 2>/dev/null || warn "nvidia-suspend szolgáltatások nem engedélyezhetők."; }
  
  case $I_DE in
    xfce)
      systemctl enable lightdm
      sed -i 's/^#\?greeter-session=.*/greeter-session=lightdm-gtk-greeter/' /etc/lightdm/lightdm.conf
      sed -i 's/^#\?display-setup-script=.*/display-setup-script=numlockx on/' /etc/lightdm/lightdm.conf
      # LightDM X11 kényszerítés (Wayland tiltása)
      if grep -q "^#\?user-session=" /etc/lightdm/lightdm.conf; then
        sed -i 's/^#\?user-session=.*/user-session=xfce/' /etc/lightdm/lightdm.conf
      else
        sed -i '/\[Seat:\*\]/a user-session=xfce' /etc/lightdm/lightdm.conf
      fi
      if [[ -n $GTK_THEME && -f /etc/lightdm/lightdm-gtk-greeter.conf ]]; then
        ini_set /etc/lightdm/lightdm-gtk-greeter.conf greeter theme-name "$GTK_THEME"
        ini_set /etc/lightdm/lightdm-gtk-greeter.conf greeter icon-theme-name "$ICON_THEME"
      fi
      if [[ -n $KV_THEME ]]; then
        # Qt-programok (KeePassXC, qBittorrent, Okular...) sötét témája: Kvantum stílus + GTK-s ikon/betű
        grep -q '^QT_STYLE_OVERRIDE=' /etc/environment 2>/dev/null || printf 'QT_STYLE_OVERRIDE=kvantum\nQT_QPA_PLATFORMTHEME=gtk3\n' >> /etc/environment
      fi
      ;;
    gnome)
      systemctl enable gdm
      # Wayland ne legyen letiltva (régi/kézi custom.conf felülírhatja)
      [[ -f /etc/gdm/custom.conf ]] && sed -i 's/^WaylandEnable=false/#WaylandEnable=false/' /etc/gdm/custom.conf
      ;;
    kde)   systemctl enable sddm ;;
  esac

  say "GRUB beállítások (os-prober, időtúllépés)"
  local grub_dir="/boot/grub"
  setvar() {
    if grep -q "^#\?$1=" /etc/default/grub; then sed -i "s|^#\?$1=.*|$1=$2|" /etc/default/grub
    else echo "$1=$2" >> /etc/default/grub; fi
  }
  setvar GRUB_DISABLE_OS_PROBER false
  setvar GRUB_TIMEOUT 5
  if [[ $I_GPU == nvidia ]] && ! grep -q 'nvidia-drm.modeset' /etc/default/grub; then
    sed -i 's|^\(GRUB_CMDLINE_LINUX_DEFAULT="[^"]*\)"|\1 nvidia-drm.modeset=1 nvidia-drm.fbdev=1"|' /etc/default/grub
  fi

  mkdir -p "$grub_dir/themes"
  grub_theme_on() {   # <téma-mappa neve>
    setvar GRUB_THEME "\"$grub_dir/themes/$1/theme.txt\""
    setvar GRUB_GFXMODE "\"1920x1080,auto\""
    setvar GRUB_GFXPAYLOAD_LINUX keep
    sed -i -E 's|^(GRUB_TERMINAL(_OUTPUT)?=.*console.*)|#\1|' /etc/default/grub
  }
  case $I_GRUBTHEME in
    blackice|bunnyram)
      local gt=$I_GRUBTHEME
      say "GRUB téma ($gt) telepítése GitHubról"
      if curl -fsSL -o /tmp/repo.tar.gz "https://github.com/${I_GH_USER}/${I_GH_REPO}/archive/refs/heads/${I_GH_BRANCH}.tar.gz" \
         && tar -xzf /tmp/repo.tar.gz -C /tmp; then
        local extracted_dir="/tmp/${I_GH_REPO}-${I_GH_BRANCH}"
        if [[ -f "$extracted_dir/$gt/theme.txt" ]]; then
          rm -rf "$grub_dir/themes/$gt"
          cp -r "$extracted_dir/$gt" "$grub_dir/themes/$gt"
          grub_theme_on "$gt"
        else
          warn "A repóban nincs $gt/theme.txt, téma nélkül folytatom."
        fi
      else
        warn "A GRUB téma letöltése nem sikerült, téma nélkül folytatom."
      fi
      rm -rf /tmp/repo.tar.gz "/tmp/${I_GH_REPO}-${I_GH_BRANCH}" 2>/dev/null || true
      ;;
    *) say "GRUB téma nélkül" ;;
  esac

  say "GRUB telepítése (UEFI)"
  mkdir -p /run/udev
  [[ -d /udev-host ]] && mount --bind /udev-host /run/udev
  local ok_grub=0
  # 1) rendes NVRAM-bejegyzéssel
  if grub-install --target=x86_64-efi --efi-directory="$I_ESP" --bootloader-id=GRUB --recheck; then ok_grub=1
  else warn "grub-install (NVRAM-bejegyzéssel) nem sikerült."; fi
  # 2) fallback útvonal (EFI/BOOT/BOOTX64.EFI): új ESP-nél, vagy ha az 1) elhasalt.
  #    Meglévő (pl. Windows-os) ESP-n NEM írjuk felül a közös fallback fájlt.
  if [[ $I_ESP_FORMATTED == 1 || $ok_grub == 0 ]]; then
    grub-install --target=x86_64-efi --efi-directory="$I_ESP" --bootloader-id=GRUB --removable --recheck && ok_grub=1 \
      || warn "grub-install --removable sem sikerült."
  fi
  grub-mkconfig -o "$grub_dir/grub.cfg"
  mountpoint -q /run/udev && umount /run/udev
  if (( ok_grub == 0 )) || [[ ! -s "$grub_dir/grub.cfg" ]]; then
    warn "A GRUB telepítése NEM sikerült!"
    return 1
  fi
  grep -q 'menuentry' "$grub_dir/grub.cfg" || { warn "A grub.cfg-ben nincs menüpont!"; return 1; }
}


aur_build() {
  local pkgs=()
  has aur      && pkgs+=(yay-bin)
  has chrome   && pkgs+=(google-chrome)
  has printer  && pkgs+=(hplip-plugin)
  has rustdesk && pkgs+=(rustdesk-bin)
  has glava    && pkgs+=(glava)
  has glava && [[ $I_DE == xfce ]] && pkgs+=(ksuperkey)
  has brave    && pkgs+=(brave-bin)
  has video    && pkgs+=(losslesscut-bin)
  # ProtonUp-Qt: előbb a Python-függőségei (AUR), ez a sorrend számít
  has gaming   && pkgs+=(python-inputs protonup-qt)   # a python-steam a protonup-qt függőségeként települ
  # Android SDK: az "android-sdk" az alap, a másik kettő ráépül
  has devtools && pkgs+=(android-sdk android-sdk-platform-tools android-sdk-build-tools android-sdk-cmdline-tools-latest)
  # GNOME: Rewaita (téma-színezés) + modern ikontéma
  [[ $I_DE == gnome ]] && pkgs+=(rewaita)
  aur_install "${pkgs[@]}"
  if has rustdesk && pacman -Q rustdesk-bin >/dev/null 2>&1; then
    systemctl enable rustdesk || warn "A rustdesk szolgáltatás engedélyezése nem sikerült."
  fi
}

# Felesleges alkalmazások: gnome-tour (Bemutató), GTK Icon Browser (gtk3/gtk4-demos). Ami más csomag függősége, marad, de eltűnik a menüből.
remove_unneeded() {
  local p f
  for p in gnome-tour gtk3-demos gtk4-demos; do
    pacman -Qq "$p" >/dev/null 2>&1 && { pacman -Rns --noconfirm "$p" >/dev/null 2>&1 || warn_quiet "$p más csomag függősége, megtartva (elrejtve)"; }
  done
  mkdir -p /usr/local/share/applications
  for f in org.gtk.IconBrowser3 org.gtk.IconBrowser4 org.gnome.Tour; do
    [[ -e /usr/share/applications/$f.desktop ]] || continue
    printf '[Desktop Entry]\nType=Application\nName=%s\nNoDisplay=true\n' "$f" > "/usr/local/share/applications/$f.desktop"
  done
}
warn_quiet() { printf '%s\n' "$*" >> /var/log/arch-install.extra.log; }

# GNOME külső: Win12X-Fantasy (Dark, Compact) GTK/shell-téma, Reversal ikonok, Oxanium + JetBrains Mono betűk
install_gnome_look() {
  local tmp; tmp=$(mktemp -d)
  say "GNOME: téma, ikonok, betűtípusok"
  if [[ ! -d /usr/share/themes/Win12X-Fantasy-Dark-Compact ]]; then
    git clone --depth 1 https://github.com/yeyushengfan258/Win12X-Fantasy-gtk-theme.git "$tmp/gtk" >/dev/null 2>&1 \
      && (cd "$tmp/gtk" && ./install.sh -d /usr/share/themes -t default -c dark -s compact >/dev/null 2>&1) \
      || warn "A Win12X-Fantasy téma telepítése nem sikerült."
  fi
  if [[ ! -d /usr/share/icons/Reversal-dark ]]; then
    git clone --depth 1 https://github.com/yeyushengfan258/Reversal-icon-theme.git "$tmp/rev" >/dev/null 2>&1 \
      && (cd "$tmp/rev" && ./install.sh -d /usr/share/icons >/dev/null 2>&1) \
      || warn "A Reversal ikontéma telepítése nem sikerült."
  fi
  [[ -d /usr/share/icons/Reversal-dark ]] || install_tela
  # Oxanium (Google Fonts, változtatható súlyú betű)
  mkdir -p /usr/local/share/fonts/oxanium
  curl -fsSL -o "/usr/local/share/fonts/oxanium/Oxanium[wght].ttf" \
      "https://raw.githubusercontent.com/google/fonts/main/ofl/oxanium/Oxanium%5Bwght%5D.ttf" \
    || warn "Az Oxanium betűtípus letöltése nem sikerült."
  fc-cache -f >/dev/null 2>&1
  rm -rf "$tmp"
}

# Témák telepítése gyökérként: sok téma-telepítő a $HOME-ba (a chrootban: /root) tesz, ahol a felhasználó nem látja.
# Ezért ideiglenes HOME-mal futtatjuk, majd a végeredményt a rendszerszintű mappákba másoljuk.
kde_theme_install() {   # kde_theme_install <repo-url> [telepítő-argumentumok...]
  local url=$1 tmp hm; shift
  tmp=$(mktemp -d); hm=$tmp/home; mkdir -p "$hm"
  if git clone --depth 1 "$url" "$tmp/src" >/dev/null 2>&1 \
     && (cd "$tmp/src" && HOME=$hm XDG_DATA_HOME=$hm/.local/share ./install.sh "$@" >/dev/null 2>&1); then
    [[ -d $hm/.local/share ]] && cp -a "$hm/.local/share/." /usr/share/ 2>/dev/null
    [[ -d $hm/.config/Kvantum ]] && { mkdir -p /usr/share/Kvantum; cp -a "$hm/.config/Kvantum/." /usr/share/Kvantum/; }
    [[ -d $hm/.icons ]] && cp -a "$hm/.icons/." /usr/share/icons/ 2>/dev/null
    SRC_DIR_LAST=$tmp/src
    cp -a "$tmp/src" "${tmp}.src" 2>/dev/null; SRC_DIR_LAST=${tmp}.src
    rm -rf "$tmp"; return 0
  fi
  rm -rf "$tmp"; return 1
}

# KDE külső: Endless (Windows11-Endless) globális téma + Win11 ikonok + Afterglow kurzor + SDDM-téma
install_kde_look() {
  case ${I_KDELOOK:-modern} in modern) install_kde_modern; return 0 ;; none) return 0 ;; esac
  local tmp h="/home/$I_USER" f g k v line mark="/home/$I_USER/.config/.bluelight-endless"
  tmp=$(mktemp -d)
  say "KDE: Endless téma"
  if kde_theme_install https://github.com/yeyushengfan258/Endless-kde.git; then
    mkdir -p /usr/share/sddm/themes /etc/sddm.conf.d
    cp -r "${SRC_DIR_LAST}/sddm/6.0/Windows11-Endless" /usr/share/sddm/themes/ 2>/dev/null \
      && printf '[Theme]\nCurrent=Windows11-Endless\n' > /etc/sddm.conf.d/10-theme.conf
    rm -rf "$SRC_DIR_LAST"
    [[ -d /usr/share/plasma/look-and-feel/com.github.yeyushengfan258.Windows11-Endless ]] \
      || warn "Az Endless téma fájljai nem kerültek a /usr/share/plasma alá."
  else
    warn "Az Endless KDE-téma telepítése nem sikerült."; rm -rf "$tmp"; return 0
  fi
  kde_theme_install https://github.com/yeyushengfan258/Win11-icon-theme.git -d /usr/share/icons || warn "A Win11 ikontéma telepítése nem sikerült."
  rm -rf "${SRC_DIR_LAST:-/nonexistent}"
  kde_theme_install https://github.com/yeyushengfan258/Afterglow-cursors.git || warn "Az Afterglow kurzortéma telepítése nem sikerült."
  rm -rf "${SRC_DIR_LAST:-/nonexistent}"
  # A téma saját alapbeállításai a felhasználónak (új home-nál, vagy ha még nem történt meg)
  if [[ $I_HOME_NEW == 1 || ! -e $mark ]]; then
    mkdir -p "$h/.config/Kvantum"
    printf '[General]\ntheme=Windows11-Endless\n' > "$h/.config/Kvantum/kvantum.kvconfig"
    f=$(ls /usr/share/plasma/look-and-feel/com.github.yeyushengfan258.Windows11-Endless/contents/defaults 2>/dev/null)
    {
      echo "kdeglobals|KDE|LookAndFeelPackage|com.github.yeyushengfan258.Windows11-Endless"
      [[ -n $f ]] && sed -nE 's/^\[([^]]+)\]\[([^]]+)\]$/@\1|\2/p;s/^([A-Za-z0-9_]+)=(.*)$/=\1|\2/p' "$f" \
        | awk -F'|' '/^@/{file=substr($1,2);grp=$2;next}/^=/{print file"|"grp"|"substr($1,2)"|"$2}'
    } > "$tmp/kde.keys"
    while IFS='|' read -r f g k v; do
      [[ -n $f && -n $k ]] || continue
      runuser -l "$I_USER" -c "kwriteconfig6 --file '$f' --group '$g' --key '$k' '$v'" 2>/dev/null
    done < "$tmp/kde.keys"
    : > "$mark"; chown "$I_USER:$I_USER" "$mark" "$h/.config/Kvantum" "$h/.config/Kvantum/kvantum.kvconfig" 2>/dev/null
  fi
  rm -rf "$tmp"
}

# KDE: modern sötét kinézet, GNOME-szerű elrendezéssel (felső sáv + alul lebegő dokk)
install_kde_modern() {
  local h="/home/$I_USER" mark="/home/$I_USER/.config/.bluelight-kde-modern" wall=/usr/share/backgrounds/kde-wallpaper.jpg
  say "KDE: modern sötét kinézet (felső sáv + dokk)"
  [[ $I_HOME_NEW == 1 || ! -e $mark ]] || return 0
  kw() { runuser -l "$I_USER" -c "kwriteconfig6 --file '$1' --group '$2' --key '$3' '$4'" 2>/dev/null; }
  # SDDM: sddm-astronaut-theme (modern, animált bejelentkező)
  if git clone --depth 1 https://github.com/keyitdev/sddm-astronaut-theme.git /usr/share/sddm/themes/sddm-astronaut-theme >/dev/null 2>&1; then
    cp -r /usr/share/sddm/themes/sddm-astronaut-theme/Fonts/* /usr/share/fonts/ 2>/dev/null; fc-cache -f >/dev/null 2>&1
    [[ -e /usr/share/sddm/themes/sddm-astronaut-theme/Themes/black_hole.conf ]] \
      && sed -i 's|^ConfigFile=.*|ConfigFile=Themes/black_hole.conf|' /usr/share/sddm/themes/sddm-astronaut-theme/metadata.desktop
    mkdir -p /etc/sddm.conf.d
    printf '[Theme]\nCurrent=sddm-astronaut-theme\n' > /etc/sddm.conf.d/10-theme.conf
    printf '[General]\nInputMethod=qtvirtualkeyboard\n' > /etc/sddm.conf.d/virtualkbd.conf
  else
    warn "Az SDDM Astronaut téma letöltése nem sikerült, marad az alap bejelentkező."
  fi
  kw kdeglobals KDE LookAndFeelPackage org.kde.breezedark.desktop
  kw kdeglobals General ColorScheme BreezeDark
  [[ -d /usr/share/icons/Papirus-Dark ]] && kw kdeglobals Icons Theme Papirus-Dark
  # háttérkép: a saját repóból (assets/kde-wallpaper.jpg), ha fel van töltve
  mkdir -p /usr/share/backgrounds
  curl -fsSL --max-time 60 -o "$wall" https://raw.githubusercontent.com/pbalee/arch-install/main/assets/kde-wallpaper.jpg 2>/dev/null || rm -f "$wall"
  # a panelek (felső sáv + lebegő dokk) az első bejelentkezéskor készülnek el, mert ehhez futó Plasma kell
  cat > /usr/local/bin/bluelight-kde-layout <<'EOSH'
#!/usr/bin/env bash
LOG="$HOME/.cache/bluelight-kde-layout.log"; mkdir -p "$HOME/.cache"
JS='
panels().forEach(function(p){ p.remove(); });
var top = new Panel(); top.location = "top"; top.height = 30; top.floating = true;
top.addWidget("org.kde.plasma.kickoff");
top.addWidget("org.kde.plasma.panelspacer");
top.addWidget("org.kde.plasma.digitalclock");
top.addWidget("org.kde.plasma.weather");
top.addWidget("org.kde.plasma.panelspacer");
top.addWidget("org.kde.plasma.systemtray");
var dock = new Panel(); dock.location = "bottom"; dock.height = 58; dock.floating = true; dock.alignment = "center"; dock.lengthMode = "fit";
var t = dock.addWidget("org.kde.plasma.icontasks");
t.currentConfigGroup = ["General"];
t.writeConfig("launchers", ["applications:org.kde.dolphin.desktop","applications:org.kde.konsole.desktop","applications:org.kde.kate.desktop","applications:firefox.desktop","applications:steam.desktop","applications:systemsettings.desktop"]);
'
for i in $(seq 1 40); do
  qdbus6 org.kde.plasmashell /PlasmaShell org.kde.PlasmaShell.evaluateScript 'print(1)' >/dev/null 2>&1 && break
  sleep 3
done
sleep 4
{ echo "== $(date)"; qdbus6 org.kde.plasmashell /PlasmaShell org.kde.PlasmaShell.evaluateScript "$JS"; echo "rc=$?"; } >> "$LOG" 2>&1
W=/usr/share/backgrounds/kde-wallpaper.jpg
[[ -r $W ]] && plasma-apply-wallpaperimage "$W" >> "$LOG" 2>&1
rm -f "$HOME/.config/autostart/bluelight-kde-layout.desktop"
EOSH
  chmod 755 /usr/local/bin/bluelight-kde-layout
  mkdir -p "$h/.config/autostart"
  printf '[Desktop Entry]\nType=Application\nName=Bluelight KDE layout\nExec=/usr/local/bin/bluelight-kde-layout\nX-KDE-autostart-after=panel\n' > "$h/.config/autostart/bluelight-kde-layout.desktop"
  : > "$mark"
  chown -R "$I_USER:$I_USER" "$h/.config/autostart" "$mark" 2>/dev/null
}

# Tela ikontéma (modern): csak a standard színváltozat, közvetlenül GitHubról (az AUR-csomag mind a 15 színt építi, nagyon lassú)
install_tela() {
  local tmp; tmp=$(mktemp -d)
  [[ -d /usr/share/icons/Tela-dark ]] && return 0
  say "Tela ikontéma"
  if git clone --depth 1 https://github.com/vinceliuice/Tela-icon-theme.git "$tmp/t" >/dev/null 2>&1 \
     && (cd "$tmp/t" && ./install.sh -d /usr/share/icons standard >/dev/null 2>&1); then
    gtk-update-icon-cache -f /usr/share/icons/Tela-dark >/dev/null 2>&1 || true
  else
    warn "A Tela ikontéma telepítése nem sikerült, marad a Papirus."
  fi
  rm -rf "$tmp"
}



# Firefox: Adblock Plus, uBlock Origin, Dark Reader (szabályzatfájl; az első indításkor települnek, letilthatók)
firefox_addons() {
  local d=/usr/lib/firefox/distribution
  mkdir -p "$d"
  cat > "$d/policies.json" <<'FFEOF'
{
  "policies": {
    "ExtensionSettings": {
      "uBlock0@raymondhill.net": {
        "installation_mode": "normal_installed",
        "install_url": "https://addons.mozilla.org/firefox/downloads/latest/ublock-origin/latest.xpi"
      },
      "addon@darkreader.org": {
        "installation_mode": "normal_installed",
        "install_url": "https://addons.mozilla.org/firefox/downloads/latest/darkreader/latest.xpi"
      },
      "adblockplus@adblockplus.org": {
        "installation_mode": "normal_installed",
        "install_url": "https://addons.mozilla.org/firefox/downloads/latest/adblock-plus/latest.xpi"
      }
    }
  }
}
FFEOF
}

# qBittorrent alapbeállítások (új home-nál, vagy ha még nincs konfig): oldalsáv elrejtve, letöltés közben dupla kattintás =
# célkönyvtár megnyitása, a .torrent fájl törlése a hozzáadás után (megszakított hozzáadásnál is)
qbittorrent_setup() {
  local f="/home/$I_USER/.config/qBittorrent/qBittorrent.conf"
  [[ $I_HOME_NEW == 1 || ! -e $f ]] || return 0
  mkdir -p "$(dirname "$f")"
  cat > "$f" <<'QBEOF'
[Core]
AutoDeleteAddedTorrentFile=Always

[GUI]
MainWindow\FiltersSidebarVisible=false

[BitTorrent]
Session\Port=45682

[LegalNotice]
Accepted=true

[Preferences]
Downloads\DblClOnTorDl=1
QBEOF
  chown -R "$I_USER:$I_USER" "/home/$I_USER/.config/qBittorrent" 2>/dev/null
}

# git_ext <uuid> <git-url> [célmappa]: GNOME-bővítmény telepítése GitHubról (rendszerszinten)
git_ext() {
  local uuid=$1 url=$2 base=${3:-/usr/share/gnome-shell/extensions} tmp
  local dest="$base/$uuid"
  [[ -f $dest/metadata.json ]] && return 0
  tmp=$(mktemp -d)
  if git clone --depth 1 "$url" "$tmp/src" >/dev/null 2>&1 && grep -q "\"uuid\": *\"$uuid\"" "$tmp/src/metadata.json" 2>/dev/null; then
    mkdir -p "$dest"
    cp -r "$tmp/src/." "$dest/"
    rm -rf "$dest/.git" "$dest/.github" "$dest/install.sh" "$dest/zip.sh" "$dest/README.md"
    [[ -d $dest/schemas ]] && glib-compile-schemas "$dest/schemas"
    chmod -R u=rwX,go=rX "$dest"
    say "GNOME-bővítmény: $uuid"
  else
    warn "A GNOME-bővítmény ($uuid) telepítése nem sikerült."
  fi
  rm -rf "$tmp"
}

# build_ext <uuid> <git-url>: GNOME-bővítmény GitHubról, forrásból építve (make zip) és rendszerszinten telepítve
build_ext() {
  local uuid=$1 url=$2 dest=/usr/share/gnome-shell/extensions/$1 tmp z
  [[ -f $dest/metadata.json ]] && return 0
  pacman -S --needed --noconfirm make zip unzip gettext glib2-devel >/dev/null 2>&1 \
    || pacman -S --needed --noconfirm make zip unzip gettext >/dev/null 2>&1
  tmp=$(mktemp -d)
  if git clone --depth 1 "$url" "$tmp/src" >/dev/null 2>&1 \
     && (cd "$tmp/src" && make zip >/dev/null 2>&1) \
     && z=$(ls "$tmp"/src/*.zip 2>/dev/null | head -n1) && [[ -n $z ]]; then
    mkdir -p "$dest"
    unzip -qo "$z" -d "$dest"
    [[ -d $dest/schemas && ! -f $dest/schemas/gschemas.compiled ]] && glib-compile-schemas "$dest/schemas"
    chmod -R u=rwX,go=rX "$dest"
    say "GNOME-bővítmény (forrásból építve): $uuid"
  else
    warn "A GNOME-bővítmény ($uuid) építése nem sikerült."
  fi
  rm -rf "$tmp"
}

# set-max-refresh: a legnagyobb elérhető képfrissítés (pl. 144 Hz) az aktuális felbontáson
install_max_refresh() {
  cat > /usr/local/bin/set-max-refresh <<'PYEOF2'
#!/usr/bin/env python3
"""A monitorokat az aktuális felbontás legnagyobb elérhető frissítési frekvenciájára állítja (pl. 144 Hz).
GNOME: Mutter DisplayConfig (D-Bus) | KDE: kscreen-doctor | egyéb (X11): xrandr. Minden belépéskor lefut;
ha már a legnagyobb a frissítés, nem változtat. Napló: ~/.cache/set-max-refresh.log"""
import json, os, re, subprocess, sys, time

LOG = os.path.expanduser('~/.cache/set-max-refresh.log')

def log(*a):
    try:
        os.makedirs(os.path.dirname(LOG), exist_ok=True)
        with open(LOG, 'a') as f:
            f.write(time.strftime('%F %T ') + ' '.join(str(x) for x in a) + '\n')
    except Exception:
        pass

def plan(monitors):
    """GNOME: -> {connector: mode_id} csak ott, ahol van gyorsabb mód ugyanazon a felbontáson"""
    out = {}
    for spec, modes, _p in monitors:
        cur = next((m for m in modes if m[6].get('is-current')), None)
        if not cur:
            continue
        same = [m for m in modes if m[1] == cur[1] and m[2] == cur[2]]
        best = max(same, key=lambda m: m[3])
        if best[3] > cur[3] + 0.5:
            out[spec[0]] = best[0]
    return out

def kde_plan(data):
    """KDE (kscreen-doctor -j): -> [(kimenet, mód-azonosító)]"""
    res = []
    for o in data.get('outputs', []):
        if not o.get('enabled'):
            continue
        modes = o.get('modes', [])
        cur = next((m for m in modes if m.get('id') == o.get('currentModeId')), None)
        if not cur:
            continue
        same = [m for m in modes if m.get('size') == cur.get('size')]
        best = max(same, key=lambda m: m.get('refreshRate', 0))
        if best.get('refreshRate', 0) > cur.get('refreshRate', 0) + 0.5:
            res.append((o['name'], best['id']))
    return res

def gnome():
    from gi.repository import Gio, GLib
    proxy = None
    for _ in range(30):
        try:
            bus = Gio.bus_get_sync(Gio.BusType.SESSION, None)
            proxy = Gio.DBusProxy.new_sync(bus, Gio.DBusProxyFlags.NONE, None,
                'org.gnome.Mutter.DisplayConfig', '/org/gnome/Mutter/DisplayConfig',
                'org.gnome.Mutter.DisplayConfig', None)
            serial, monitors, logicals, _props = proxy.call_sync(
                'GetCurrentState', None, Gio.DBusCallFlags.NONE, -1, None).unpack()
            if monitors:
                break
        except Exception as e:
            log('GNOME: várakozás a Mutterre:', e)
        time.sleep(2)
    else:
        log('GNOME: a Mutter nem érhető el'); return 1
    for spec, modes, _p in monitors:
        log('monitor', spec[0], 'módok:', sorted({round(m[3], 1) for m in modes}, reverse=True)[:8])
    choice = plan(monitors)
    log('terv:', choice)
    if not choice:
        return 0
    cur_mode = {s[0]: next((mo[0] for mo in ms if mo[6].get('is-current')), '') for s, ms, _ in monitors}
    lms = [(lm[0], lm[1], lm[2], lm[3], lm[4],
            [(m[0], choice.get(m[0], cur_mode.get(m[0], '')), {}) for m in lm[5]], {}) for lm in logicals]
    arg = GLib.Variant('(uua(iiduba(ssa{sv}))a{sv})', (serial, 2, lms, {}))
    proxy.call_sync('ApplyMonitorsConfig', arg, Gio.DBusCallFlags.NONE, -1, None)
    log('beállítva')
    return 0

def kde():
    for _ in range(15):
        r = subprocess.run(['kscreen-doctor', '-j'], capture_output=True, text=True)
        try:
            data = json.loads(r.stdout)
            if data.get('outputs'):
                break
        except Exception:
            pass
        time.sleep(2)
    else:
        log('KDE: a kscreen-doctor nem ad kimenetet'); return 1
    todo = kde_plan(data)
    log('KDE terv:', todo)
    for name, mid in todo:
        subprocess.run(['kscreen-doctor', f'output.{name}.mode.{mid}'])
    return 0

def xrandr():
    txt = subprocess.run(['xrandr'], capture_output=True, text=True).stdout
    out = None; block = {}
    for line in txt.splitlines():
        m = re.match(r'^(\S+) connected', line)
        if m:
            out = m.group(1); block[out] = []; continue
        if out and re.match(r'^\s+\d+x\d+', line):
            block[out].append(line.split())
        elif line and not line[0].isspace():
            out = None
    for o, rows in block.items():
        cur = None
        for r in rows:
            for tok in r[1:]:
                if '*' in tok:
                    cur = (r[0], float(re.sub(r'[^0-9.]', '', tok)))
        if not cur:
            continue
        best = max(((float(re.sub(r'[^0-9.]', '', t)), r[0]) for r in rows if r[0] == cur[0] for t in r[1:]
                    if re.sub(r'[^0-9.]', '', t)), default=None)
        log('xrandr', o, 'jelenlegi', cur, 'legjobb', best)
        if best and best[0] > cur[1] + 0.5:
            subprocess.run(['xrandr', '--output', o, '--mode', cur[0], '--rate', str(best[0])])
    return 0

if __name__ == '__main__':
    try:
        de = os.environ.get('XDG_CURRENT_DESKTOP', '')
        if 'GNOME' in de:
            rc = gnome()
        elif 'KDE' in de and os.environ.get('XDG_SESSION_TYPE') == 'wayland':
            rc = kde()
        else:
            rc = xrandr()
        sys.exit(rc)
    except Exception as e:
        log('HIBA:', repr(e))
        sys.exit(0)
PYEOF2
  chmod +x /usr/local/bin/set-max-refresh
  mkdir -p /etc/xdg/autostart
  cat > /etc/xdg/autostart/set-max-refresh.desktop <<'EOF'
[Desktop Entry]
Type=Application
Name=Legnagyobb képfrissítés
Exec=/usr/local/bin/set-max-refresh
OnlyShowIn=GNOME;XFCE;KDE;
NoDisplay=true
EOF
}

# GNOME: bővítmények, alapértelmezett beállítások (dconf), billentyűparancsok, GDM numlock
gnome_setup() {
  local pic_dir=${1:-/home/$I_USER/Képek}
  local ed=/usr/share/gnome-shell/extensions miss=()

  say "GNOME-bővítmények"
  # Compiz-bővítmények: GitHubról (a metadata szerint GNOME 51-ig támogatottak)
  git_ext compiz-windows-effect@hermes83.github.com https://github.com/hermes83/compiz-windows-effect.git
  git_ext compiz-alike-magic-lamp-effect@hermes83.github.com https://github.com/hermes83/compiz-alike-magic-lamp-effect.git
  build_ext desktop-cube@schneegans.github.com https://github.com/Schneegans/Desktop-Cube.git
  # A többi a pacstrap-pel jött; ami nem érhető el a hivatalos tárolóban, azt AUR-ból pótoljuk
  [[ -d $ed/appindicatorsupport@rgcjonas.gmail.com ]] || miss+=(gnome-shell-extension-appindicator)
  [[ -d $ed/dash-to-dock@micxgx.gmail.com ]]          || miss+=(gnome-shell-extension-dash-to-dock)
  [[ -d $ed/blur-my-shell@aunetx ]]                   || miss+=(gnome-shell-extension-blur-my-shell)
  aur_install "${miss[@]}"

  say "GNOME alapbeállítások (dconf) és billentyűparancsok"
  cat > /usr/local/bin/open-terminal <<'TERM'
#!/usr/bin/env bash
# Super+T: az első elérhető terminál
for t in kgx gnome-terminal xfce4-terminal konsole xterm; do
  command -v "$t" >/dev/null 2>&1 && exec "$t" "$@"
done
TERM
  chmod +x /usr/local/bin/open-terminal

  mkdir -p /etc/dconf/profile /etc/dconf/db/local.d /etc/dconf/db/gdm.d
  # Rendszerszintű ALAPÉRTÉKEK: a felhasználó saját módosításai (és egy megtartott /home beállításai) felülírják
  printf 'user-db:user\nsystem-db:local\n' > /etc/dconf/profile/user
  cat > /etc/dconf/db/local.d/00-bluelight <<'DCONF'
[org/gnome/desktop/interface]
color-scheme='prefer-dark'
gtk-theme='Materia-dark'
icon-theme='Papirus-Dark'

[org/gnome/desktop/input-sources]
sources=[('xkb', 'hu')]

[org/gnome/desktop/peripherals/keyboard]
numlock-state=true
remember-numlock-state=true

[org/gnome/desktop/sound]
event-sounds=false

[org/gnome/desktop/wm/preferences]
num-workspaces=4
resize-with-right-button=true
action-middle-click-titlebar='lower'
button-layout='icon,menu:minimize,maximize,close'

[org/gnome/desktop/wm/keybindings]
show-desktop=['<Super>d']

[org/gnome/settings-daemon/plugins/media-keys]
home=['<Super>e']
custom-keybindings=['/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/custom0/']

[org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/custom0]
name='Terminál'
command='open-terminal'
binding='<Super>t'

[org/gnome/mutter]
dynamic-workspaces=false

[org/gnome/nautilus/preferences]
default-sort-order='type'

[org/gnome/shell]
enabled-extensions=['dash-to-dock@micxgx.gmail.com', 'appindicatorsupport@rgcjonas.gmail.com', 'blur-my-shell@aunetx', 'compiz-windows-effect@hermes83.github.com', 'compiz-alike-magic-lamp-effect@hermes83.github.com', 'desktop-cube@schneegans.github.com', 'user-theme@gnome-shell-extensions.gcampax.github.com']
favorite-apps=['firefox.desktop', 'org.gnome.Settings.desktop', 'com.mattjakeman.ExtensionManager.desktop', 'org.gnome.tweaks.desktop', 'org.gnome.Calendar.desktop', 'org.gnome.Nautilus.desktop', 'galculator.desktop', 'org.xfce.mousepad.desktop', 'org.gnome.Console.desktop']

[org/gnome/shell/extensions/dash-to-dock]
disable-overview-on-startup=true
dock-position='BOTTOM'
dash-max-icon-size=48
background-opacity=0.8
custom-theme-shrink=true
height-fraction=0.9
show-apps-at-top=true
show-mounts=false
show-trash=false

[org/gnome/shell/extensions/com/github/hermes83/compiz-windows-effect]
preset='R'

[org/gnome/shell/extensions/desktop-cube]
last-first-gap=false

# Energiakezelés kikapcsolva: nincs kijelző-kikapcsolás, altatás, elhomályosítás
[org/gnome/desktop/session]
idle-delay=uint32 0

[org/gnome/settings-daemon/plugins/power]
sleep-inactive-ac-type='nothing'
sleep-inactive-battery-type='nothing'
idle-dim=false
DCONF
  # Háttérkép (a letöltött Wallpaper.jpg; világos és sötét módhoz is)
  if [[ -f $pic_dir/Wallpaper.jpg ]]; then
    cat >> /etc/dconf/db/local.d/00-bluelight <<WPCONF

[org/gnome/desktop/background]
picture-options='zoom'
picture-uri='file://$pic_dir/Wallpaper.jpg'
picture-uri-dark='file://$pic_dir/Wallpaper.jpg'
WPCONF
  fi

  # GDM bejelentkező képernyő: numlock alapból BE
  cat > /etc/dconf/profile/gdm <<'EOF'
user-db:user
system-db:gdm
file-db:/usr/share/gdm/greeter-dconf-defaults
EOF
  cat > /etc/dconf/db/gdm.d/01-numlock <<'EOF'
[org/gnome/desktop/peripherals/keyboard]
numlock-state=true
remember-numlock-state=true

# A bejelentkező képernyő se altasson
[org/gnome/settings-daemon/plugins/power]
sleep-inactive-ac-type='nothing'
sleep-inactive-battery-type='nothing'
EOF
  install_max_refresh
  # Külső: ikon (Reversal-dark > Tela-dark > Papirus-Dark), GTK/shell-téma, betűtípusok
  local ui_sz=10 doc_sz=10 mono_sz=10   # betűméretek (pt) – itt állítható
  GN_ICON=Papirus-Dark
  [[ -d /usr/share/icons/Tela-dark    ]] && GN_ICON=Tela-dark
  [[ -d /usr/share/icons/Reversal-dark ]] && GN_ICON=Reversal-dark
  {
    echo "[org/gnome/desktop/interface]"
    echo "icon-theme='$GN_ICON'"
    if [[ -d /usr/share/themes/Win12X-Fantasy-Dark-Compact ]]; then
      echo "gtk-theme='Win12X-Fantasy-Dark-Compact'"
    fi
    fc-list 2>/dev/null | grep -qi oxanium && echo "font-name='Oxanium @wght=400 $ui_sz'"
    fc-list 2>/dev/null | grep -qi 'JetBrains Mono' && echo "document-font-name='JetBrains Mono Light @wght=300 $doc_sz'"
    fc-list 2>/dev/null | grep -qi 'Fira Code' && echo "monospace-font-name='Fira Code $mono_sz'"
    if [[ -d /usr/share/themes/Win12X-Fantasy-Dark-Compact ]]; then
      printf "\n[org/gnome/shell/extensions/user-theme]\nname='Win12X-Fantasy-Dark-Compact'\n"
    fi
  } > /etc/dconf/db/local.d/10-look
  dconf update || warn "dconf update nem sikerült – a GNOME alapbeállítások nem lépnek életbe."

  # Qt-programok (KeePassXC, qBittorrent, Okular, Kdenlive...) sötét témája: Kvantum MateriaDark
  local h="/home/$I_USER"
  grep -q '^QT_STYLE_OVERRIDE=' /etc/environment 2>/dev/null || printf 'QT_STYLE_OVERRIDE=kvantum\nQT_QPA_PLATFORMTHEME=gtk3\n' >> /etc/environment
  mkdir -p "$h/.config/Kvantum"
  [[ $I_HOME_NEW == 1 || ! -e $h/.config/Kvantum/kvantum.kvconfig ]] && printf '[General]\ntheme=MateriaDark\n' > "$h/.config/Kvantum/kvantum.kvconfig"
  [[ $I_HOME_NEW == 1 || ! -e $h/.config/kdeglobals ]] && printf '[Icons]\nTheme=%s\n' "$GN_ICON" > "$h/.config/kdeglobals"
  return 0
}


# <xfce4-panel.xml> <ikon-útvonal>: a Whisker menü gomb ikonja (xfconf-ban van, nem rc-fájlban)
set_whisker_icon() {
  local x=$1 icon=$2 tmp
  [[ -f $x ]] || return 0
  tmp=$(mktemp)
  if awk -v icon="$icon" '
       /<property name="plugin-[0-9]+" type="string" value="whiskermenu"/ { inw=1; print; next }
       inw && /<property name="plugin-[0-9]+"/ { inw=0 }
       inw && /name="button-icon"/ { sub(/value="[^"]*"/, "value=\"" icon "\""); seen=1 }
       { print }
       END { exit seen ? 0 : 3 }' "$x" > "$tmp"; then
    cat "$tmp" > "$x"
  else
    # nincs még button-icon: beszúrjuk (önzáró és gyerekes plugin-bejegyzés is lehet)
    if grep -qE '<property name="plugin-[0-9]+" type="string" value="whiskermenu"/>' "$x"; then
      sed -i -E 's|(<property name="plugin-[0-9]+" type="string" value="whiskermenu")/>|\1>\n      <property name="button-icon" type="string" value="'"$icon"'"/>\n    </property>|' "$x"
    else
      sed -i -E '/<property name="plugin-[0-9]+" type="string" value="whiskermenu">/a\      <property name="button-icon" type="string" value="'"$icon"'"/>' "$x"
    fi
  fi
  rm -f "$tmp"
}

# <xml> <csatorna> <szülő-property> <kulcs> <érték>: string típusú xfconf-beállítás fájlban
set_xfconf_string() {
  local x=$1 ch=$2 parent=$3 key=$4 val=$5
  if [[ ! -f $x ]]; then
    printf '<?xml version="1.0" encoding="UTF-8"?>\n\n<channel name="%s" version="1.0">\n  <property name="%s" type="empty">\n    <property name="%s" type="string" value="%s"/>\n  </property>\n</channel>\n' \
      "$ch" "$parent" "$key" "$val" > "$x"
  elif grep -q "name=\"$key\" type=\"string\"" "$x"; then
    sed -i -E "s#(name=\"$key\" type=\"string\" value=\")[^\"]*\"#\1$val\"#" "$x"
  elif grep -q "<property name=\"$parent\" type=\"empty\">" "$x"; then
    sed -i -E "/<property name=\"$parent\" type=\"empty\">/a\\    <property name=\"$key\" type=\"string\" value=\"$val\"/>" "$x"
  else
    sed -i "s#</channel>#  <property name=\"$parent\" type=\"empty\">\n    <property name=\"$key\" type=\"string\" value=\"$val\"/>\n  </property>\n</channel>#" "$x"
  fi
}

# <xfce4-desktop.xml> <kép>: minden monitor / munkaterület háttere erre a képre
set_wallpaper_xml() {
  local x=$1 img=$2
  [[ -f $x ]] || return 1
  sed -i -E 's#(name="(last-image|image-path)" type="string" value=")[^"]*"#\1'"$img"'"#g' "$x"
}

# <thunar.xml>: a rejtett fájlok alapból ne látszódjanak
thunar_hidden_off() {
  local x=$1
  [[ -f $x ]] || return 0
  if grep -q 'name="last-show-hidden"' "$x"; then
    sed -i -E 's#(name="last-show-hidden" type="bool" value=")true"#\1false"#' "$x"
  else
    sed -i 's#</channel>#  <property name="last-show-hidden" type="bool" value="false"/>\n</channel>#' "$x"
  fi
}

# ini_set <fájl> <[szakasz]> <kulcs> <érték>
ini_set() {
  local f=$1 sec=$2 key=$3 val=$4 tmp
  mkdir -p "$(dirname "$f")"; [[ -f $f ]] || : > "$f"
  tmp=$(mktemp)
  awk -v sec="$sec" -v key="$key" -v val="$val" '
    BEGIN { insec=0; done=0 }
    /^\[/ { if (insec && !done) { print key "=" val; done=1 } insec = ($0 == "[" sec "]"); print; next }
    insec && index($0, key "=") == 1 { print key "=" val; done=1; next }
    { print }
    END { if (!done) { if (!insec) print "[" sec "]"; print key "=" val } }' "$f" > "$tmp" && cat "$tmp" > "$f"
  rm -f "$tmp"
}

# Profilkép: ~/.face (Whisker menü, Mugshot) + AccountsService (bejelentkező képernyő)
set_avatar() {
  local img=$1 h="/home/$I_USER"
  [[ -f $img ]] || return 0
  if [[ $I_HOME_NEW == 1 || ! -e $h/.face ]]; then
    cp -f "$img" "$h/.face"
    chown "$I_USER:$I_USER" "$h/.face"; chmod 644 "$h/.face"
  fi
  mkdir -p /var/lib/AccountsService/users /var/lib/AccountsService/icons
  chmod 755 /var/lib/AccountsService /var/lib/AccountsService/icons; chmod 700 /var/lib/AccountsService/users
  cp -f "$img" "/var/lib/AccountsService/icons/$I_USER"; chmod 644 "/var/lib/AccountsService/icons/$I_USER"
  printf '[User]\nIcon=/var/lib/AccountsService/icons/%s\n' "$I_USER" > "/var/lib/AccountsService/users/$I_USER"
  chmod 600 "/var/lib/AccountsService/users/$I_USER"
}

# Audacious Winamp-skin: a repó Skins/*.wsz fájljai -> ~/.local/share/audacious/Skins + [skins] skin=
audacious_skin() {
  local h="/home/$I_USER" src=/tmp/repo-src f skin="" cfg dir
  local -a files=()
  rm -rf "$src"; mkdir -p "$src"
  if ! { curl -fsSL -o /tmp/repo-src.tar.gz "https://github.com/${I_GH_USER}/${I_GH_REPO}/archive/refs/heads/${I_GH_BRANCH}.tar.gz" \
         && tar -xzf /tmp/repo-src.tar.gz -C "$src" --strip-components=1; }; then
    warn "A repó letöltése nem sikerült, az Audacious skin kimarad."; rm -rf "$src" /tmp/repo-src.tar.gz; return 0
  fi
  shopt -s nullglob
  files=("$src/Winamp Skins"/*.wsz "$src/Winamp Skins"/*.zip "$src"/Skins/*.wsz "$src"/Skins/*.zip)
  shopt -u nullglob
  if (( ${#files[@]} == 0 )); then
    say "Nincs "Winamp Skins/*.wsz" a GitHub-repóban, az Audacious skin kimarad."
    rm -rf "$src" /tmp/repo-src.tar.gz; return 0
  fi
  dir="$h/.local/share/audacious/Skins"
  mkdir -p "$dir"
  for f in "${files[@]}"; do cp -f "$f" "$dir/"; [[ ${f##*/} == "$I_AUD_SKIN" ]] && skin=${f##*/}; done
  [[ -n $skin ]] || skin=${files[0]##*/}
  cfg="$h/.config/audacious/config"
  if [[ $I_HOME_NEW == 1 ]] || ! grep -q '^skin=' "$cfg" 2>/dev/null; then
    ini_set "$cfg" skins skin "$dir/$skin"
  fi
  chown -R "$I_USER:$I_USER" "$h/.local/share/audacious" "$h/.config/audacious"
  say "Audacious skin: $skin"
  rm -rf "$src" /tmp/repo-src.tar.gz
}


# GLava (hangvizualizáló): minden asztali környezetben; a ksuperkey csak XFCE-hez kell
glava_setup() {
  local h="/home/$I_USER"
  has glava || return 0
  mkdir -p "$h/.config/autostart" "$h/.local/bin"
  autostart() {
    local f="$h/.config/autostart/$1.desktop"
    if [[ -e $f && $I_HOME_NEW != 1 ]]; then cat >/dev/null; else cat > "$f"; fi
  }
  mkdir -p "$h/.config/glava"
  cp -rn /etc/xdg/glava/. "$h/.config/glava/" 2>/dev/null || true
  # Sötét ("feketés") színek: sima GLSL kifejezés (a GLava @fg: kötése nélkül), csak ha a sor egysoros;
  # az eredeti fájl .orig néven megmarad. A saját módosításodat nem írjuk felül.
  local gd="$h/.config/glava" gf expr
  if [[ $I_HOME_NEW == 1 || ! -e $gd/.bluelight-dark ]]; then
    for gf in bars radial graph; do
      [[ -f $gd/$gf.glsl ]] || continue
      grep -q '^#define COLOR .*[^\\]$' "$gd/$gf.glsl" || continue
      grep -q '^#define GRADIENT' "$gd/$gf.glsl" || continue
      expr='d'; [[ $gf == graph ]] && expr='pos'
      cp --update=none "$gd/$gf.glsl" "$gd/$gf.glsl.orig"
      sed -i -E "s|^#define COLOR .*|#define COLOR mix(#222222, #3c3c3c, clamp($expr / GRADIENT, 0, 1))|" "$gd/$gf.glsl"
    done
    touch "$gd/.bluelight-dark"
  fi
  cat > "$h/.local/bin/glava-start" <<'GLV'
#!/usr/bin/env bash
# GLava indító: az aktuális kijelző geometriáját beírja az rc.glsl-be, majd elindítja a vizualizálót.
mkdir -p "$HOME/.cache" "$HOME/.config/glava"
exec >>"$HOME/.cache/glava-autostart.log" 2>&1
echo "=== $(date) ==="
command -v glava >/dev/null || { echo "glava nincs telepítve"; exit 1; }
[[ -f $HOME/.config/glava/rc.glsl ]] || cp -rn /etc/xdg/glava/. "$HOME/.config/glava/"
for _ in $(seq 1 40); do pgrep -x xfdesktop >/dev/null || pgrep -x gnome-shell >/dev/null || pgrep -x plasmashell >/dev/null; [[ $? -eq 0 ]] && break; sleep 1; done
sleep 5
g=$(xrandr --listmonitors 2>/dev/null | awk '/\*/ {print $3; exit}')
[[ -n $g ]] || g=$(xrandr --listmonitors 2>/dev/null | awk 'NR==2 {print $3}')
if [[ $g =~ ^([0-9]+)/[0-9]+x([0-9]+)/[0-9]+\+(-?[0-9]+)\+(-?[0-9]+)$ ]]; then
rc="$HOME/.config/glava/rc.glsl"
sed -i '/#request setgeometry/d' "$rc"
printf '#request setgeometry %s %s %s %s\n' "${BASH_REMATCH[3]}" "${BASH_REMATCH[4]}" "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}" >> "$rc"
echo "geometria: ${BASH_REMATCH[3]} ${BASH_REMATCH[4]} ${BASH_REMATCH[1]} ${BASH_REMATCH[2]}"
else
echo "a kijelző geometriája nem állapítható meg ('$g')"
fi
exec glava --desktop
GLV
  chmod +x "$h/.local/bin/glava-start"
  autostart glava <<EOF
[Desktop Entry]
Type=Application
Name=GLava
Exec=$h/.local/bin/glava-start
Hidden=false
NoDisplay=false
X-GNOME-Autostart-enabled=true
EOF
  [[ $I_DE == xfce ]] && command -v ksuperkey >/dev/null 2>&1 && autostart ksuperkey <<EOF
[Desktop Entry]
Type=Application
Name=KSuperKey
Exec=ksuperkey
Hidden=false
NoDisplay=false
X-GNOME-Autostart-enabled=true
EOF
  return 0
}

xfce_user_setup() {
  local pic_dir=$1 h="/home/$I_USER" rc xml="/home/$I_USER/.config/xfce4/xfconf/xfce-perchannel-xml"
  mkdir -p "$h/.config/autostart" "$xml" "$h/.local/bin"

  # autostart <név> <stdin: .desktop tartalom> – új home-nál felülírjuk (a profilból származó régit is),
  # meglévő home-nál a felhasználó fájlját nem bántjuk
  autostart() {
    local f="$h/.config/autostart/$1.desktop"
    if [[ -e $f && $I_HOME_NEW != 1 ]]; then cat >/dev/null; else cat > "$f"; fi
  }

  if [[ $I_HOME_NEW == 1 ]]; then
    # Profil nélkül az alap panel "Alkalmazások" menüje helyett Whisker menü kerül a panelre
    if [[ ! -f $xml/xfce4-panel.xml && -f /etc/xdg/xfce4/panel/default.xml ]]; then
      sed 's/value="applicationsmenu"/value="whiskermenu"/' /etc/xdg/xfce4/panel/default.xml > "$xml/xfce4-panel.xml"
    fi
    # A Whisker menü gombjának ikonja: ~/Képek/menu.png (a panel-beállításban)
    [[ -f $pic_dir/menu.png ]] && set_whisker_icon "$xml/xfce4-panel.xml" "$pic_dir/menu.png"
    # Thunar: rejtett fájlok alapból rejtve
    thunar_hidden_off "$xml/thunar.xml"

    # Háttérkép: a profil (régi gépről származó) beállítását átírjuk, és első belépéskor
    # még egyszer, a tényleges monitorokra is beállítjuk (a chrootban nincs D-Bus / xfconf).
    if [[ -f $pic_dir/Wallpaper.jpg ]]; then
      set_wallpaper_xml "$xml/xfce4-desktop.xml" "$pic_dir/Wallpaper.jpg" || true
      cat > "$h/.local/bin/set-wallpaper-once" <<'WPEOF'
#!/usr/bin/env bash
img=$1
mkdir -p "$HOME/.cache"; exec >>"$HOME/.cache/set-wallpaper.log" 2>&1
for _ in $(seq 1 40); do pgrep -x xfdesktop >/dev/null && break; sleep 1; done
sleep 4
mapfile -t props < <(xfconf-query -c xfce4-desktop -l | grep '/last-image$')
for m in $(xrandr --listmonitors 2>/dev/null | awk 'NR>1 {print $NF}'); do
  props+=("/backdrop/screen0/monitor${m}/workspace0/last-image")
done
for p in "${props[@]}"; do
  xfconf-query -c xfce4-desktop -p "$p" -n -t string -s "$img"
  xfconf-query -c xfce4-desktop -p "${p%last-image}image-style" -n -t int -s 5
done
xfdesktop --reload 2>/dev/null
rm -f "$HOME/.config/autostart/set-wallpaper-once.desktop"
WPEOF
      chmod +x "$h/.local/bin/set-wallpaper-once"
      autostart set-wallpaper-once <<EOF
[Desktop Entry]
Type=Application
Name=Háttérkép beállítása (egyszeri)
Exec=$h/.local/bin/set-wallpaper-once "$pic_dir/Wallpaper.jpg"
Hidden=false
NoDisplay=false
X-GNOME-Autostart-enabled=true
EOF
    fi
  fi

  # Sötét téma: GTK + ablakkeret + ikonok + Qt/Kvantum (új home-nál a profil régi beállítását is felülírja)
  if [[ -n $GTK_THEME ]]; then
    if [[ $I_HOME_NEW == 1 || ! -e $xml/xsettings.xml ]]; then
      set_xfconf_string "$xml/xsettings.xml" xsettings Net ThemeName "$GTK_THEME"
      set_xfconf_string "$xml/xsettings.xml" xsettings Net IconThemeName "$ICON_THEME"
    fi
    if [[ $I_HOME_NEW == 1 || ! -e $xml/xfwm4.xml ]]; then
      set_xfconf_string "$xml/xfwm4.xml" xfwm4 general theme "$WM_THEME"
    fi
    mkdir -p "$h/.config/gtk-3.0" "$h/.config/gtk-4.0" "$h/.config/Kvantum"
    if [[ $I_HOME_NEW == 1 || ! -e $h/.config/gtk-3.0/settings.ini ]]; then
      printf '[Settings]\ngtk-theme-name=%s\ngtk-icon-theme-name=%s\ngtk-application-prefer-dark-theme=1\n' "$GTK_THEME" "$ICON_THEME" > "$h/.config/gtk-3.0/settings.ini"
    fi
    if [[ $I_HOME_NEW == 1 || ! -e $h/.config/gtk-4.0/settings.ini ]]; then
      printf '[Settings]\ngtk-application-prefer-dark-theme=1\n' > "$h/.config/gtk-4.0/settings.ini"
    fi
    if [[ -n $KV_THEME && ( $I_HOME_NEW == 1 || ! -e $h/.config/Kvantum/kvantum.kvconfig ) ]]; then
      printf '[General]\ntheme=%s\n' "$KV_THEME" > "$h/.config/Kvantum/kvantum.kvconfig"
    fi
    # KDE/KF6 programok (Okular) ikontémája
    if [[ $I_HOME_NEW == 1 || ! -e $h/.config/kdeglobals ]]; then
      printf '[Icons]\nTheme=%s\n' "$ICON_THEME" > "$h/.config/kdeglobals"
    fi
  fi

  if has screensaver && command -v xscreensaver >/dev/null 2>&1; then
    autostart xscreensaver <<EOF
[Desktop Entry]
Type=Application
Name=XScreenSaver
Exec=xscreensaver -no-splash
Hidden=false
NoDisplay=false
X-GNOME-Autostart-enabled=true
EOF
    # Képernyővédő: GL Matrix, 10 perc után indul, a zárolás (jelszó) a képernyővédő indulása után 30 perccel
    if [[ $I_HOME_NEW == 1 || ! -e $h/.xscreensaver ]]; then
      cat > "$h/.xscreensaver" <<'XSC'
timeout:	0:10:00
cycle:		0:10:00
lock:		True
lockTimeout:	0:30:00
passwdTimeout:	0:00:30
dpmsEnabled:	False
visualID:	default
installColormap:	True
verbose:	False
splash:		False
fade:		True
unfade:		False
mode:		one
selected:	0
programs:	\
		GL: glmatrix -root			    \n\

XSC
    fi
    # XFCE energiakezelő: minden automatikus kikapcsolás / alvás TILTVA
    rc="$xml/xfce4-power-manager.xml"
    if [[ $I_HOME_NEW == 1 || ! -e $rc ]]; then
      cat > "$rc" <<'PMXML'
<?xml version="1.0" encoding="UTF-8"?>
<channel name="xfce4-power-manager" version="1.0">
  <property name="xfce4-power-manager" type="empty">
    <property name="dpms-enabled" type="bool" value="false"/>
    <property name="blank-on-ac" type="int" value="0"/>
    <property name="blank-on-battery" type="int" value="0"/>
    <property name="dpms-on-ac-sleep" type="uint" value="0"/>
    <property name="dpms-on-ac-off" type="uint" value="0"/>
    <property name="dpms-on-battery-sleep" type="uint" value="0"/>
    <property name="dpms-on-battery-off" type="uint" value="0"/>
    <property name="inactivity-on-ac" type="uint" value="14"/>
    <property name="inactivity-on-battery" type="uint" value="14"/>
    <property name="lock-screen-suspend-hibernate" type="bool" value="false"/>
  </property>
</channel>
PMXML
    fi
  fi
}

phase2() {
  say "Csomagadatbázis frissítése"
  pacman -Sy --noconfirm

  runuser -l "$I_USER" -c "LANG=$I_LOCALE xdg-user-dirs-update" 2>/dev/null

  say "GitHub képek letöltése a lokalizált felhasználói mappába"
  local pic_dir
  pic_dir=$(runuser -l "$I_USER" -c "xdg-user-dir PICTURES" 2>/dev/null)
  [[ -n $pic_dir ]] || pic_dir="/home/$I_USER/Képek"
  mkdir -p "$pic_dir"; chown "$I_USER:$I_USER" "$pic_dir"
  dl_pic "$pic_dir" Avatar.png
  dl_pic "$pic_dir" Wallpaper.jpg
  dl_pic "$pic_dir" menu.png

  PROFILE_RESTORED=0
  if has profile && [[ $I_DE == xfce && $I_HOME_NEW == 1 ]]; then
    say "XFCE profil visszatöltése"
    if curl -fsSL -o /tmp/xfce-backup.tar.gz "$I_XFCE_URL" && tar -xzf /tmp/xfce-backup.tar.gz -C "/home/$I_USER"; then
      PROFILE_RESTORED=1
    else
      warn "Az XFCE profil letöltése/kicsomagolása nem sikerült."
    fi
    rm -f /tmp/xfce-backup.tar.gz
  fi

  set_avatar "$pic_dir/Avatar.png"

  if has flatpak; then
    flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo || true
  fi

  need_aur && aur_build
  [[ $I_DE == gnome ]] && install_gnome_look
  [[ $I_DE == kde   ]] && install_kde_look
  [[ $I_DE == gnome ]] && gnome_setup "$pic_dir"
  remove_unneeded
  [[ $I_DE == xfce ]] && xfce_user_setup "$pic_dir"
  [[ $I_DE != none ]] && glava_setup
  audacious_skin
  firefox_addons
  qbittorrent_setup
  godot_android_setup
  has terep2 && install_terep2
  has solidcraft && install_solidcraft
  has wxscreensaver && install_wxscreensaver
  fix_home_owner
}

rm -f /tmp/.pn
case "${1:-}" in
  phase1) phase1 ;;
  phase2) phase2 ;;
esac
CHROOT
  chmod +x /mnt/root/chroot-setup.sh
}

configure_system() {
  write_chroot_script
  step "Chroot fázis 1"
  pbar 46 "Chroot fázis 1: alapbeállítások, GRUB"
  must mkdir -p /mnt/udev-host
  mount --bind /run/udev /mnt/udev-host 2>/dev/null || true
  run_logged env PROG_BASE=46 PROG_RANGE=14 PROG_K=6 PROG_ROWS=${PROG_ROWS:-} PROG_COLS=${PROG_COLS:-} arch-chroot /mnt /root/chroot-setup.sh phase1 || P1_FAIL=1
  umount /mnt/udev-host 2>/dev/null || true
  rmdir /mnt/udev-host 2>/dev/null || true

  if [[ ${P1_FAIL:-0} == 1 ]]; then
    warn "A fázis 1 hibával állt le (lásd fent / $LOG_FILE) – GRUB vagy alapbeállítás hiányos lehet."
    prog_end
    yn "Hiba" "A rendszerkonfiguráció hibát jelzett.\n\nMégis folytassam (felhasználó, jelszó, AUR)?" || { cp "$LOG_FILE" /mnt/var/log/arch-install.log 2>/dev/null; die "Megszakítva. Napló: $LOG_FILE"; }
  fi

  step "Jelszavak beállítása"
  printf '%s:%s\n' root "$ROOTPW"        | arch-chroot /mnt chpasswd
  printf '%s:%s\n' "$USERNAME_" "$USERPW" | arch-chroot /mnt chpasswd

  step "Chroot fázis 2 (AUR, profilok, Képek)"
  pbar 62 "Chroot fázis 2: AUR, témák, profilok"
  run_logged env PROG_BASE=62 PROG_RANGE=36 PROG_K=16 PROG_ROWS=${PROG_ROWS:-} PROG_COLS=${PROG_COLS:-} arch-chroot /mnt /root/chroot-setup.sh phase2 || warn "A fázis 2 figyelmeztetéssel zárult (AUR/profil), lásd $LOG_FILE"

  rm -f /mnt/root/install.env /mnt/root/chroot-setup.sh
  cp "$LOG_FILE" /mnt/var/log/arch-install.log 2>/dev/null || true
  [[ -s $WARN_FILE ]] && cat "$WARN_FILE" >> /mnt/var/log/arch-install-warnings.txt
  return 0
}

finish() {
  local el=$(( SECONDS - ${INSTALL_START:-$SECONDS} )) dur
  dur=$(printf '%d perc %02d mp' $(( el / 60 )) $(( el % 60 )))
  prog_end
  printf 'A telepítés időtartama: %s\n' "$dur" >> "$LOG_FILE"
  printf 'A telepítés időtartama: %s\n' "$dur" >> /mnt/var/log/arch-install.log 2>/dev/null
  if [[ -s /mnt/var/log/arch-install-warnings.txt ]]; then
    dialog --backtitle "$BACKTITLE" --title "Figyelmeztetések a telepítés közben" --exit-label "Tovább" \
      --textbox /mnt/var/log/arch-install-warnings.txt 0 0
    cp /mnt/var/log/arch-install-warnings.txt /root/arch-install-warnings.txt 2>/dev/null || true
  fi
  sync
  umount -R /mnt 2>/dev/null || true
  swapoff -a 2>/dev/null || true
  clear
  printf '%s=== A telepítés elkészült!  (időtartam: %s) ===%s\n  Teljes napló:        /var/log/arch-install.log\n  Hibák, kihagyások:   /var/log/arch-install-warnings.txt\n\n' "$GRN" "$dur" "$RST"
  printf '\a'
  local usb_txt="\Z1\ZbHÚZD KI A TELEPÍTŐ PENDRIVE-OT,\Zn majd indítsd újra a gépet."
  (( ${USB_ASKED:-0} )) && usb_txt="A pendrive-ot már kihúztad.\n\nIndítsuk újra a gépet most?"
  (( ${USB_ASKED:-0} )) || usb_txt+="\n\n(Ha a pendrive bent volt a telepítés alatt, a GRUB-menüben megjelenhet egy felesleges bejegyzés róla;\n a pendrive nélkül futtatott \Zbsudo grub-mkconfig -o /boot/grub/grub.cfg\Zn eltünteti.)"
  if dialog --colors --backtitle "$BACKTITLE" --title "KÉSZ" --yes-label "Újraindítás" --no-label "Kilépés" \
       --yesno "\Z2\ZbA telepítés elkészült!\Zn  (időtartam: $dur)\n\n$usb_txt" 14 70; then
    reboot
  fi
}

# A pendrive a memóriába töltött élő rendszernél már a telepítés ELŐTT kihúzható (az os-prober így nem veszi fel a menübe)
usb_notice() {
  USB_ASKED=0
  [[ -e /run/archiso/copytoram ]] || return 0
  printf '\a'
  dialog --colors --backtitle "$BACKTITLE" --title "Pendrive" --ok-label "Kihúztam, mehet" \
    --msgbox "Az élő rendszer a memóriából fut, a telepítő pendrive-ra már nincs szükség.\n\n\Z1\ZbHÚZD KI A PENDRIVE-OT MOST,\Zn és utána nyomj Entert.\n\n(Így az os-prober sem teszi fel a GRUB-menübe.)" 12 66
  USB_ASKED=1
}

main() {
  : > "$LOG_FILE"
  set_console
  banner
  read -r _
  preflight
  set_console   # a terminus-font ekkor már biztosan fent van
  ask_basics
  ask_software
  ask_disk
  confirm_all
  usb_notice
  INSTALL_START=$SECONDS   # az utolsó megerősítés (Enter) pillanata
  prog_init
  pbar 2 "Lemezek előkészítése"
  prepare_disks
  pbar 8 "Alaprendszer telepítése (pacstrap)"
  install_base
  pbar 45 "Rendszerbeállítás"
  configure_system
  pbar 100 "Kész"
  finish
}
main "$@"
