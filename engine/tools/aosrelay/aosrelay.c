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
 *   AOS_RELAY_LOG      fichier journal (chemin Windows ; erreurs, et trace
 *                      détaillée si AOS_RELAY_TRACE est posé)
 *
 * Protocole avec le relais (docs/SOLOQ.md) : une ligne
 * « AOSR1 <session> <pair>\n », réponse « OK\n », puis des trames
 * [longueur u32 LE][pair u8][données] dans les deux sens (pair de destination
 * à l'envoi, 0 = tous les autres ; pair d'origine à la réception).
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
        if (frame[4] == PEER_ECHO && size >= 12) {
            DWORD sent = *(DWORD *)(buf + 8), rtt = GetTickCount() - sent;
            rttSum += rtt; rttCount++;
            if (rtt > rttMax) rttMax = rtt;
            if (rttCount == 10) {
                error("aller-retour relais : moyenne %lu ms, max %lu ms", rttSum / rttCount, rttMax);
                rttSum = rttCount = rttMax = 0;
            }
        } else if (((AOSR_HEADER *)buf)->magic == AOSR_MAGIC) {
            trace("<- pair %u, %lu octets", frame[4], size);
            IDirectPlaySP_HandleMessage(sp, buf + sizeof(AOSR_HEADER), size - sizeof(AOSR_HEADER), buf);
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
    char msg[12];
    (void)unused;
    while (!stopping) {
        Sleep(1000);
        *(DWORD *)(msg + 8) = GetTickCount();
        relay_send(PEER_ECHO, msg, sizeof(msg));
    }
    return 0;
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
