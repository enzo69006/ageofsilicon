/*
 * aosrelay.dll — fournisseur de services DirectPlay « Age of Silicon Relay ».
 *
 * Le jeu croit jouer en réseau, mais tout son trafic DirectPlay passe par une
 * seule connexion TCP sortante vers le relais du serveur soloQ, qui le
 * recopie à l'autre joueur de la partie. Aucun port à ouvrir, quel que soit
 * le réseau des joueurs, et l'hôte n'a pas besoin d'être joignable.
 *
 * Chaque joueur de la partie a un numéro de pair donné par le serveur
 * (1 = celui qui crée la partie, 2 = celui qui la rejoint). C'est la seule
 * « adresse » du fournisseur : elle est dans l'en-tête de chaque message et
 * dans les données de chaque joueur (SetSPPlayerData), à la place d'une IP.
 *
 * Réglages lus dans l'environnement (posés par launch.sh lobby) :
 *   AOS_RELAY          hôte:port du relais
 *   AOS_RELAY_SESSION  GUID de la partie ({…}, donné par le serveur)
 *   AOS_RELAY_PEER     1 ou 2
 *   AOS_RELAY_LATENCY  latence annoncée à DirectPlay, en ms (défaut 50)
 *   AOS_RESULT_HOOK    (essais) emplacement de set_game_status dans un exe
 *                      inconnu : « vt1[,vt2]:index:off_name:off_status » (hexa)
 *   AOS_RELAY_LOG      fichier journal (chemin Windows ; erreurs, et trace
 *                      détaillée si AOS_RELAY_TRACE est posé)
 *
 * Protocole avec le relais (docs/SOLOQ.md) : une ligne
 * « AOSR1 <session> <pair>\n », réponse « OK\n », puis des trames
 * [longueur u32 LE][pair u8][données] dans les deux sens (pair de destination
 * à l'envoi, 0 = tous les autres ; pair d'origine à la réception).
 *
 * Résultat automatique : le fournisseur est chargé dans le jeu. Il remplace,
 * dans la vtable des joueurs, RGE_Player::set_game_status (état 1 = victoire,
 * 2 = défaite ; voir la décompilation CC0 github.com/dcostap/aoe1-decomp) par
 * une fonction qui appelle l'originale puis envoie au serveur (pair 253)
 * « R <nom du joueur> <état> ». Les deux jeux calculent la même partie : le
 * serveur classe quand ils sont d'accord.
 *
 * Copyright 2026 Age of Silicon. LGPL-2.1 ou ultérieure (comme les patchs
 * Wine du projet) ; l'interface DPSP vient de l'en-tête de Wine.
 */
#define INITGUID
#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "dplaysp.h"

#define AOSR_MAGIC 0x52534F41 /* "AOSR" */
#define MAX_FRAME (1024 * 1024)
#define PEER_SERVER 253 /* trame pour le serveur lui-même (résultat) */
#define PEER_ECHO 254 /* le relais renvoie la trame à l'expéditeur : mesure du temps d'aller-retour */

#pragma pack(push, 1)
typedef struct {
    DWORD magic;
    DWORD peer; /* pair d'origine */
} AOSR_HEADER;

typedef struct {
    DWORD peer; /* pair qui héberge ce joueur */
} AOSR_PLAYERDATA;
#pragma pack(pop)

__declspec(dllexport) DWORD gdwDPlaySPRefCount = 0;

static IDirectPlaySP *sp;
static SOCKET relay = INVALID_SOCKET;
static CRITICAL_SECTION sendLock;
static HANDLE recvThread;
static DWORD myPeer, nameServerPeer;
static volatile LONG stopping;
static DWORD latency = 50; /* ms, annoncée à DirectPlay (GetCaps) */
static DWORD rttSum, rttCount, rttMax;
/* temps passé dans HandleMessage (diagnostic de latence), en µs */
static LONGLONG handleMaxUs, handleSumUs; static DWORD handleCount;
static HANDLE pingThread;

static void vlog(const char *fmt, va_list ap)
{
    char path[MAX_PATH];
    SYSTEMTIME t;
    FILE *f = NULL;
    if (GetEnvironmentVariableA("AOS_RELAY_LOG", path, sizeof(path))) f = fopen(path, "a");
    if (!f) f = stderr;
    GetLocalTime(&t);
    fprintf(f, "%02d:%02d:%02d.%03d aosrelay[%lu]: ", t.wHour, t.wMinute, t.wSecond, t.wMilliseconds,
            GetCurrentProcessId());
    vfprintf(f, fmt, ap);
    fputc('\n', f);
    if (f != stderr) fclose(f); else fflush(f);
}

static void trace(const char *fmt, ...)
{
    va_list ap;
    if (!GetEnvironmentVariableA("AOS_RELAY_TRACE", NULL, 0)) return;
    va_start(ap, fmt);
    vlog(fmt, ap);
    va_end(ap);
}

static void error(const char *fmt, ...)
{
    va_list ap;
    va_start(ap, fmt);
    vlog(fmt, ap);
    va_end(ap);
}

static BOOL send_all(const char *buf, int len)
{
    while (len > 0) {
        int n = send(relay, buf, len, 0);
        if (n <= 0) return FALSE;
        buf += n;
        len -= n;
    }
    return TRUE;
}

static BOOL recv_all(char *buf, int len)
{
    while (len > 0) {
        int n = recv(relay, buf, len, 0);
        if (n <= 0) return FALSE;
        buf += n;
        len -= n;
    }
    return TRUE;
}

/* Envoie un message de DirectPlay (en-tête du fournisseur compris) au pair
 * `to` (0 = tous les autres). */
static HRESULT relay_send(DWORD to, void *message, DWORD size)
{
    AOSR_HEADER *h = message;
    unsigned char small[5 + 2048], *frame = small;
    BOOL ok;

    if (relay == INVALID_SOCKET) return DPERR_CONNECTIONLOST;
    if (size < sizeof(AOSR_HEADER) || size > MAX_FRAME) return DPERR_INVALIDPARAMS;
    h->magic = AOSR_MAGIC;
    h->peer = myPeer;
    /* en-tête de trame et message dans un seul envoi : un seul segment TCP */
    if (size > sizeof(small) - 5 && !(frame = malloc(5 + size))) return DPERR_OUTOFMEMORY;
    frame[0] = size & 0xff;
    frame[1] = (size >> 8) & 0xff;
    frame[2] = (size >> 16) & 0xff;
    frame[3] = (size >> 24) & 0xff;
    frame[4] = (unsigned char)to;
    memcpy(frame + 5, message, size);
    EnterCriticalSection(&sendLock);
    ok = send_all((char *)frame, 5 + size);
    LeaveCriticalSection(&sendLock);
    if (frame != small) free(frame);
    if (to != PEER_ECHO) trace("-> pair %lu, %lu octets", to, size);
    return ok ? DP_OK : DPERR_CONNECTIONLOST;
}

static DWORD WINAPI receive_loop(void *unused)
{
    unsigned char frame[5];
    (void)unused;
    while (!stopping) {
        DWORD size;
        char *buf;
        if (!recv_all((char *)frame, 5)) break;
        size = frame[0] | frame[1] << 8 | frame[2] << 16 | (DWORD)frame[3] << 24;
        if (size < sizeof(AOSR_HEADER) || size > MAX_FRAME) break;
        buf = malloc(size);
        if (!buf || !recv_all(buf, size)) { free(buf); break; }
        if (frame[4] == PEER_ECHO && size >= 16) {
            LARGE_INTEGER now, freq;
            DWORD rtt;
            QueryPerformanceCounter(&now);
            QueryPerformanceFrequency(&freq);
            rtt = (DWORD)((now.QuadPart - *(LONGLONG *)(buf + 8)) * 1000 / freq.QuadPart);
            rttSum += rtt; rttCount++;
            if (rtt > rttMax) rttMax = rtt;
            if (rttCount == 10) {
                error("aller-retour relais : moyenne %lu ms, max %lu ms ; DirectPlay : %lu messages, %lu µs en moyenne, max %lu µs",
                      rttSum / rttCount, rttMax, handleCount,
                      handleCount ? (DWORD)(handleSumUs / handleCount) : 0, (DWORD)handleMaxUs);
                rttSum = rttCount = rttMax = 0;
                handleSumUs = handleMaxUs = 0; handleCount = 0;
            }
        } else if (((AOSR_HEADER *)buf)->magic == AOSR_MAGIC) {
            LARGE_INTEGER t0, t1, freq;
            LONGLONG us;
            trace("<- pair %u, %lu octets", frame[4], size);
            QueryPerformanceCounter(&t0);
            IDirectPlaySP_HandleMessage(sp, buf + sizeof(AOSR_HEADER), size - sizeof(AOSR_HEADER), buf);
            QueryPerformanceCounter(&t1);
            QueryPerformanceFrequency(&freq);
            us = (t1.QuadPart - t0.QuadPart) * 1000000 / freq.QuadPart;
            handleSumUs += us; handleCount++;
            if (us > handleMaxUs) handleMaxUs = us;
        }
        free(buf);
    }
    if (!stopping) error("connexion au relais perdue");
    return 0;
}

/* Toutes les secondes, une trame d'écho : le journal donne le temps
 * d'aller-retour réel jusqu'au relais (moyenne et max sur 10 mesures). */
static DWORD WINAPI ping_loop(void *unused)
{
    char msg[16];
    LARGE_INTEGER t;
    (void)unused;
    while (!stopping) {
        Sleep(1000);
        QueryPerformanceCounter(&t);
        *(LONGLONG *)(msg + 8) = t.QuadPart;
        relay_send(PEER_ECHO, msg, sizeof(msg));
    }
    return 0;
}


/* ---- Résultat automatique ---------------------------------------------- */

typedef void(__fastcall *set_game_status_fn)(void *self, void *edx, unsigned char status);

typedef struct {
    DWORD function;       /* VA de set_game_status (vérifiée dans chaque vtable) */
    DWORD vtables[4];     /* VA des vtables de joueurs (0 = fin) */
    DWORD index;          /* entrée de set_game_status dans la vtable */
    DWORD offName;        /* char *name dans l'objet joueur */
    DWORD offStatus;      /* unsigned char game_status */
} GAME_LAYOUT;

/* Exécutables connus. Rise of Rome 1.0a (EMPIRESX.EXE, FileVersion
 * 00.01.6.1115, SHA-256 cca9b10e…c001) : set_game_status en 0x45BBD0, entrée 1
 * des vtables RGE_Player (0x544D18) et TRIBE_Player (0x549A44) ; name en +0x44,
 * game_status en +0x80. */
static const GAME_LAYOUT knownLayouts[] = {
    { 0x0045BBD0, { 0x00544D18, 0x00549A44, 0 }, 1, 0x44, 0x80 },
};
/* début de set_game_status : mov al,[esp+4] */
static const unsigned char setGameStatusStart[] = { 0x8A, 0x44, 0x24, 0x04 };

static GAME_LAYOUT layout;
static set_game_status_fn origSetGameStatus[4];

static void report_status(void *self, unsigned char status)
{
    char msg[8 + 64];
    const char *name = *(const char **)((char *)self + layout.offName);
    int n;
    if (IsBadReadPtr(name, 1)) return;
    n = snprintf(msg + 8, sizeof(msg) - 8, "R %.32s %u", name, status);
    if (n <= 0) return;
    error("résultat vu dans le jeu : %s %s", name, status == 1 ? "gagne" : "perd");
    relay_send(PEER_SERVER, msg, 8 + n);
}

#define HOOK(i) \
    static void __fastcall hook_set_game_status_##i(void *self, void *edx, unsigned char status) \
    { \
        unsigned char before = *((unsigned char *)self + layout.offStatus), after; \
        origSetGameStatus[i](self, edx, status); \
        after = *((unsigned char *)self + layout.offStatus); \
        if (after != before && (after == 1 || after == 2)) report_status(self, after); \
    }
HOOK(0) HOOK(1) HOOK(2) HOOK(3)
static set_game_status_fn hooks[4] = {
    hook_set_game_status_0, hook_set_game_status_1, hook_set_game_status_2, hook_set_game_status_3 };

static BOOL parse_layout_env(GAME_LAYOUT *l)
{
    char v[256], *p, *tok;
    int i = 0;
    if (!GetEnvironmentVariableA("AOS_RESULT_HOOK", v, sizeof(v))) return FALSE;
    memset(l, 0, sizeof(*l));
    p = strchr(v, ':');
    if (!p) return FALSE;
    *p++ = 0;
    for (tok = strtok(v, ","); tok && i < 4; tok = strtok(NULL, ",")) l->vtables[i++] = strtoul(tok, NULL, 16);
    return sscanf(p, "%lx:%lx:%lx", &l->index, &l->offName, &l->offStatus) == 3 && i > 0;
}

static void install_result_hook(void)
{
    HMODULE exe = GetModuleHandleA(NULL);
    IMAGE_NT_HEADERS *nt = (IMAGE_NT_HEADERS *)((char *)exe + ((IMAGE_DOS_HEADER *)exe)->e_lfanew);
    DWORD stamp = nt->FileHeader.TimeDateStamp, base = nt->OptionalHeader.ImageBase, old;
    unsigned i;

    if (!parse_layout_env(&layout)) {
        /* un exe connu : chaque vtable pointe, à l'entrée prévue, sur la fonction
         * attendue, qui commence comme prévu */
        for (i = 0; i < sizeof(knownLayouts) / sizeof(knownLayouts[0]) && !layout.vtables[0]; i++) {
            const GAME_LAYOUT *k = &knownLayouts[i];
            DWORD size = nt->OptionalHeader.SizeOfImage, j;
            BOOL ok = k->function - base < size &&
                      !memcmp((char *)exe + (k->function - base), setGameStatusStart, sizeof(setGameStatusStart));
            for (j = 0; ok && j < 4 && k->vtables[j]; j++)
                ok = k->vtables[j] - base < size &&
                     *(DWORD *)((char *)exe + (k->vtables[j] - base) + k->index * 4) == k->function;
            if (ok) layout = *k;
        }
    }
    if (!layout.vtables[0]) {
        error("exe inconnu (horodatage PE 0x%08lx) : pas de résultat automatique", stamp);
        return;
    }
    for (i = 0; i < 4 && layout.vtables[i]; i++) {
        void **slot = (void **)((char *)exe + (layout.vtables[i] - base) + layout.index * 4);
        if (!VirtualProtect(slot, 4, PAGE_READWRITE, &old)) continue;
        origSetGameStatus[i] = (set_game_status_fn)*slot;
        *slot = (void *)hooks[i];
        VirtualProtect(slot, 4, old, &old);
    }
    error("résultat automatique actif (vtable 0x%08lx, entrée %lu)", layout.vtables[0], layout.index);
}

/* Pair qui héberge le joueur idPlayer (0 si inconnu). */
static DWORD player_peer(DPID id)
{
    AOSR_PLAYERDATA *d = NULL;
    DWORD size = 0;
    if (SUCCEEDED(IDirectPlaySP_GetSPPlayerData(sp, id, (void **)&d, &size, DPSET_REMOTE)) &&
        d && size >= sizeof(*d) && d->peer)
        return d->peer;
    if (SUCCEEDED(IDirectPlaySP_GetSPPlayerData(sp, id, (void **)&d, &size, DPSET_LOCAL)) &&
        d && size >= sizeof(*d) && d->peer)
        return d->peer;
    return 0;
}

static HRESULT WINAPI cb_EnumSessions(LPDPSP_ENUMSESSIONSDATA d)
{
    trace("EnumSessions");
    return relay_send(0, d->lpMessage, d->dwMessageSize);
}

static HRESULT WINAPI cb_Reply(LPDPSP_REPLYDATA d)
{
    AOSR_HEADER *from = d->lpSPMessageHeader;
    trace("Reply");
    return relay_send(from ? from->peer : 0, d->lpMessage, d->dwMessageSize);
}

static HRESULT WINAPI cb_Send(LPDPSP_SENDDATA d)
{
    DWORD to = d->idPlayerTo ? player_peer(d->idPlayerTo) : nameServerPeer;
    if (to == myPeer) to = 0; /* ne devrait pas arriver : DirectPlay livre lui-même en local */
    return relay_send(to, d->lpMessage, d->dwMessageSize);
}

static HRESULT WINAPI cb_CreatePlayer(LPDPSP_CREATEPLAYERDATA d)
{
    AOSR_PLAYERDATA pd;
    trace("CreatePlayer %lu flags 0x%lx", d->idPlayer, d->dwFlags);
    if (!d->lpSPMessageHeader) {
        /* joueur local : les autres sauront qu'il est chez nous */
        pd.peer = myPeer;
        return IDirectPlaySP_SetSPPlayerData(sp, d->idPlayer, &pd, sizeof(pd), DPSET_REMOTE);
    }
    if (!player_peer(d->idPlayer)) {
        pd.peer = ((AOSR_HEADER *)d->lpSPMessageHeader)->peer;
        return IDirectPlaySP_SetSPPlayerData(sp, d->idPlayer, &pd, sizeof(pd), DPSET_LOCAL);
    }
    return DP_OK;
}

static HRESULT WINAPI cb_Open(LPDPSP_OPENDATA d)
{
    if (d->bCreate)
        nameServerPeer = myPeer;
    else if (d->lpSPMessageHeader)
        nameServerPeer = ((AOSR_HEADER *)d->lpSPMessageHeader)->peer;
    trace("Open create=%d, serveur de noms = pair %lu", d->bCreate, nameServerPeer);
    return DP_OK;
}

static HRESULT WINAPI cb_GetCaps(LPDPSP_GETCAPSDATA d)
{
    LPDPCAPS c = d->lpCaps;
    c->dwFlags = DPCAPS_GUARANTEEDOPTIMIZED | DPCAPS_GUARANTEEDSUPPORTED;
    c->dwMaxBufferSize = 65000;
    c->dwMaxQueueSize = 0;
    c->dwMaxPlayers = 64;
    c->dwHundredBaud = 0;
    c->dwLatency = latency;
    c->dwMaxLocalPlayers = 64;
    c->dwHeaderLength = sizeof(AOSR_HEADER);
    c->dwTimeout = 5000;
    return DP_OK;
}

static HRESULT WINAPI cb_ok_player(LPDPSP_DELETEPLAYERDATA d) { (void)d; return DP_OK; }
static HRESULT WINAPI cb_ok_creategroup(LPDPSP_CREATEGROUPDATA d) { (void)d; return DP_OK; }
static HRESULT WINAPI cb_ok_deletegroup(LPDPSP_DELETEGROUPDATA d) { (void)d; return DP_OK; }
static HRESULT WINAPI cb_ok_addtogroup(LPDPSP_ADDPLAYERTOGROUPDATA d) { (void)d; return DP_OK; }
static HRESULT WINAPI cb_ok_removefromgroup(LPDPSP_REMOVEPLAYERFROMGROUPDATA d) { (void)d; return DP_OK; }
static HRESULT WINAPI cb_Close(void) { return DP_OK; }

static HRESULT WINAPI cb_Shutdown(void)
{
    trace("Shutdown");
    InterlockedExchange(&stopping, 1);
    if (relay != INVALID_SOCKET) {
        shutdown(relay, SD_BOTH);
        closesocket(relay);
        relay = INVALID_SOCKET;
    }
    if (pingThread) {
        WaitForSingleObject(pingThread, 1500);
        CloseHandle(pingThread);
        pingThread = NULL;
    }
    if (recvThread) {
        WaitForSingleObject(recvThread, 2000);
        CloseHandle(recvThread);
        recvThread = NULL;
    }
    WSACleanup();
    return DP_OK;
}

static HRESULT connect_relay(void)
{
    char addr[256], session[64], peer[8], *colon, line[160], reply[64];
    struct addrinfo hints, *res = NULL, *ai;
    WSADATA wsa;
    int n, i;

    if (!GetEnvironmentVariableA("AOS_RELAY", addr, sizeof(addr)) ||
        !GetEnvironmentVariableA("AOS_RELAY_SESSION", session, sizeof(session)) ||
        !GetEnvironmentVariableA("AOS_RELAY_PEER", peer, sizeof(peer))) {
        error("AOS_RELAY, AOS_RELAY_SESSION ou AOS_RELAY_PEER manquant");
        return DPERR_UNAVAILABLE;
    }
    myPeer = (DWORD)atoi(peer);
    if (GetEnvironmentVariableA("AOS_RELAY_LATENCY", line, sizeof(line)) && atoi(line) > 0)
        latency = (DWORD)atoi(line);
    colon = strrchr(addr, ':');
    if (!colon || myPeer < 1 || myPeer > 255) { error("réglages du relais invalides"); return DPERR_UNAVAILABLE; }
    *colon = 0;

    if (WSAStartup(MAKEWORD(2, 2), &wsa)) return DPERR_UNAVAILABLE;
    memset(&hints, 0, sizeof(hints));
    hints.ai_family = AF_UNSPEC;
    hints.ai_socktype = SOCK_STREAM;
    if (getaddrinfo(addr, colon + 1, &hints, &res)) { error("relais introuvable : %s", addr); return DPERR_UNAVAILABLE; }
    for (ai = res; ai; ai = ai->ai_next) {
        relay = socket(ai->ai_family, ai->ai_socktype, ai->ai_protocol);
        if (relay == INVALID_SOCKET) continue;
        if (!connect(relay, ai->ai_addr, (int)ai->ai_addrlen)) break;
        closesocket(relay);
        relay = INVALID_SOCKET;
    }
    freeaddrinfo(res);
    if (relay == INVALID_SOCKET) { error("connexion au relais %s:%s impossible", addr, colon + 1); return DPERR_UNAVAILABLE; }
    i = 1;
    setsockopt(relay, IPPROTO_TCP, TCP_NODELAY, (char *)&i, sizeof(i));

    n = snprintf(line, sizeof(line), "AOSR1 %s %lu\n", session, myPeer);
    if (!send_all(line, n)) return DPERR_UNAVAILABLE;
    for (i = 0; i < (int)sizeof(reply) - 1; i++) {
        if (recv(relay, reply + i, 1, 0) != 1) { reply[i] = 0; break; }
        if (reply[i] == '\n') { reply[i] = 0; break; }
    }
    reply[sizeof(reply) - 1] = 0;
    if (strncmp(reply, "OK", 2)) {
        error("relais : %s", reply[0] ? reply : "pas de réponse");
        closesocket(relay);
        relay = INVALID_SOCKET;
        return DPERR_UNAVAILABLE;
    }
    trace("connecté au relais %s:%s, pair %lu", addr, colon + 1, myPeer);
    return DP_OK;
}

HRESULT WINAPI SPInit(LPSPINITDATA init)
{
    HRESULT hr;
    trace("SPInit (version DirectPlay 0x%08lx)", init->dwSPVersion);

    sp = init->lpISP;
    InitializeCriticalSection(&sendLock);
    InterlockedExchange(&stopping, 0);
    hr = connect_relay();
    if (FAILED(hr)) return hr;
    recvThread = CreateThread(NULL, 0, receive_loop, NULL, 0, NULL);
    pingThread = CreateThread(NULL, 0, ping_loop, NULL, 0, NULL);
    install_result_hook();

    init->lpCB->EnumSessions = cb_EnumSessions;
    init->lpCB->Reply = cb_Reply;
    init->lpCB->Send = cb_Send;
    init->lpCB->AddPlayerToGroup = cb_ok_addtogroup;
    init->lpCB->Close = cb_Close;
    init->lpCB->CreateGroup = cb_ok_creategroup;
    init->lpCB->CreatePlayer = cb_CreatePlayer;
    init->lpCB->DeleteGroup = cb_ok_deletegroup;
    init->lpCB->DeletePlayer = cb_ok_player;
    init->lpCB->GetCaps = cb_GetCaps;
    init->lpCB->Open = cb_Open;
    init->lpCB->RemovePlayerFromGroup = cb_ok_removefromgroup;
    init->lpCB->Shutdown = cb_Shutdown;
    init->dwSPHeaderSize = sizeof(AOSR_HEADER);
    init->dwSPVersion = DPSP_MAJORVERSION;
    return DP_OK;
}

BOOL WINAPI DllMain(HINSTANCE inst, DWORD reason, LPVOID reserved)
{
    (void)reserved;
    if (reason == DLL_PROCESS_ATTACH) DisableThreadLibraryCalls(inst);
    return TRUE;
}
