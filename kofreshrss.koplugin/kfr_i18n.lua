-- Texts are written in English in the code and translated here, because
-- KOReader's own catalogs do not include plugins installed by the user.
-- Each entry holds the Catalan and Spanish texts, in this order.
local M = {}

local texts = {
    ["KO FreshInk settings could not be read. The file kofreshrss.json was kept."] = {
        "No es pot llegir la configuració. S’ha conservat el fitxer kofreshrss.json.",
        "No se puede leer la configuración. Se ha conservado el archivo kofreshrss.json."},
    ["The operation could not be completed. Check the API and the free space."] = {
        "No s’ha pogut completar l’operació. Revisa l’API i l’espai disponible.",
        "No se ha podido completar la operación. Revisa la API y el espacio disponible."},
    ["Untitled"] = {"Sense títol", "Sin título"},
    ["Syncing FreshRSS…"] = {"Sincronitzant FreshRSS…", "Sincronizando FreshRSS…"},
    ["Downloading articles… %d / %d"] = {"Descarregant articles… %d / %d", "Descargando artículos… %d / %d"},
    ["New articles: %d"] = {"Articles nous: %d", "Artículos nuevos: %d"},
    ["Remaining: %d. Sync again to continue."] = {
        "Pendents: %d. Torna a sincronitzar per continuar.", "Pendientes: %d. Sincroniza otra vez para continuar."},
    ["Downloading photographs… %d / %d"] = {
        "Descarregant fotografies… %d / %d", "Descargando fotografías… %d / %d"},
    ["Downloading photographs…"] = {"Descarregant fotografies…", "Descargando fotografías…"},
    ["Photographs in the list"] = {"Fotografies a la llista", "Fotografías en la lista"},
    ["Hidden"] = {"Amagades", "Ocultas"},
    ["Small"] = {"Petites", "Pequeñas"},
    ["Large"] = {"Grans", "Grandes"},
    ["Enter an address that starts with https:// or http://, the username and the API password."] = {
        "Escriu una adreça que comenci per https:// o http://, l’usuari i la contrasenya de l’API.",
        "Escribe una dirección que empiece por https:// o http://, el usuario y la contraseña de la API."},
    ["This address does not use HTTPS. Anyone on the network could read your password and take over the account. Go on only if you trust the whole network, such as your home network or a VPN."] = {
        "Aquesta adreça no fa servir HTTPS. Qualsevol persona de la xarxa podria llegir la teva contrasenya i entrar al compte. Continua només si et refies de tota la xarxa, com la de casa o una VPN.",
        "Esta dirección no usa HTTPS. Cualquiera en la red podría leer tu contraseña y entrar en la cuenta. Continúa solo si te fías de toda la red, como la de casa o una VPN."},
    ["Connect anyway"] = {"Connecta igualment", "Conectar igualmente"},
    ["Disconnect the current account before changing it."] = {
        "Desconnecta el compte actual abans de canviar-lo.", "Desconecta la cuenta actual antes de cambiarla."},
    ["Connecting to FreshRSS…"] = {"Connectant a FreshRSS…", "Conectando con FreshRSS…"},
    ["Save the session on this device? It is stored unencrypted. Otherwise you will need the password each time you open KOReader."] = {
        "Vols desar la sessió en aquest dispositiu? Es guarda sense xifrar. Si no, caldrà la contrasenya cada cop que obris KOReader.",
        "¿Quieres guardar la sesión en este dispositivo? Se guarda sin cifrar. Si no, hará falta la contraseña cada vez que abras KOReader."},
    ["Save"] = {"Desa-la", "Guardar"},
    ["Do not save"] = {"No la desis", "No guardar"},
    ["Username"] = {"Usuari", "Usuario"},
    ["API password"] = {"Contrasenya de l’API", "Contraseña de la API"},
    ["Cancel"] = {"Cancel·la", "Cancelar"},
    ["Connect"] = {"Connecta", "Conectar"},
    ["Preparing the article…"] = {"Preparant l’article…", "Preparando el artículo…"},
    ["Getting the full text…"] = {"Baixant el text complet…", "Descargando el texto completo…"},
    ["No article was found in the page. The site may need JavaScript or a subscription."] = {
        "No s’ha trobat l’article a la pàgina. Potser el web necessita JavaScript o una subscripció.",
        "No se ha encontrado el artículo en la página. Quizá la web necesita JavaScript o una suscripción."},
    ["Mark as unread"] = {"Marca com a no llegit", "Marcar como no leído"},
    ["Mark as read"] = {"Marca com a llegit", "Marcar como leído"},
    ["Remove from favorites"] = {"Treu dels preferits", "Quitar de favoritos"},
    ["Add to favorites"] = {"Afegeix als preferits", "Añadir a favoritos"},
    ["Full text"] = {"Text complet", "Texto completo"},
    ["Feed text"] = {"Text del canal", "Texto del canal"},
    ["All feeds"] = {"Tots els canals", "Todos los canales"},
    ["Feeds"] = {"Canals", "Canales"},
    ["Mark every article in this list as read?"] = {
        "Vols marcar tots els articles d’aquesta llista com a llegits?",
        "¿Quieres marcar todos los artículos de esta lista como leídos?"},
    ["Mark them"] = {"Marca’ls", "Marcar"},
    ["Feeds and folders"] = {"Canals i carpetes", "Canales y carpetas"},
    ["Sync"] = {"Sincronitza", "Sincronizar"},
    ["Mark all as read"] = {"Marca-ho tot com a llegit", "Marcar todo como leído"},
    ["Excerpt lines: %d"] = {"Línies d’extracte: %d", "Líneas de extracto: %d"},
    ["Mark as read when turning the page"] = {"Marca com a llegits en avançar", "Marcar como leídos al avanzar"},
    ["Open articles with the full text"] = {
        "Obre els articles amb el text complet", "Abrir los artículos con el texto completo"},
    ["Feed logo in the articles"] = {"Logotip del canal als articles", "Logotipo del canal en los artículos"},
    ["Downloading logos…"] = {"Descarregant logotips…", "Descargando logotipos…"},
    ["The logos will arrive with the next sync."] = {
        "Els logotips arribaran amb la pròxima sincronització.", "Los logotipos llegarán con la próxima sincronización."},
    ["Download images when opening"] = {"Descarrega imatges en obrir", "Descargar imágenes al abrir"},
    ["All"] = {"Tots", "Todos"},
    ["Unread"] = {"No llegits", "No leídos"},
    ["Favorites"] = {"Preferits", "Favoritos"},
    ["Next: %s"] = {"Següent: %s", "Siguiente: %s"},
    ["This is the last article in the list."] = {"És l’últim article de la llista.", "Es el último artículo de la lista."},
    ["Next article"] = {"Següent article", "Artículo siguiente"},
    ["Back to the list"] = {"Torna a la llista", "Volver a la lista"},
    ["Added to favorites"] = {"Afegit als preferits", "Añadido a favoritos"},
    ["Removed from favorites"] = {"Tret dels preferits", "Quitado de favoritos"},
    ["Articles"] = {"Articles", "Artículos"},
    ["Save the session unencrypted"] = {"Desa la sessió sense xifrar", "Guardar la sesión sin cifrar"},
    ["Connect to FreshRSS"] = {"Connecta a FreshRSS", "Conectar con FreshRSS"},
    ["Disconnect"] = {"Desconnecta", "Desconectar"},
    ["Remove the session, the index and the pending changes? HTML and EPUB files are kept."] = {
        "Vols eliminar la sessió, l’índex i els canvis pendents? Els fitxers HTML i EPUB es conservaran.",
        "¿Quieres eliminar la sesión, el índice y los cambios pendientes? Los archivos HTML y EPUB se conservarán."},
    ["Read"] = {"Llegit", "Leído"},
    ["Favorite"] = {"Preferit", "Favorito"},
    ["Language"] = {"Idioma", "Idioma"},
    ["Same as KOReader"] = {"El mateix que KOReader", "El mismo que KOReader"},
    ["There are no articles in this view."] = {"No hi ha articles en aquesta vista.", "No hay artículos en esta vista."},
    ["%d–%d of %d"] = {"%d–%d de %d", "%d–%d de %d"},
    ["The feed did not include the text of this article."] = {
        "El canal no ha inclòs el text d’aquest article.", "El canal no ha incluido el texto de este artículo."},
    ["Check the username and the API password."] = {
        "Revisa l’usuari i la contrasenya de l’API.", "Revisa el usuario y la contraseña de la API."},
    ["FreshRSS did not confirm the changes."] = {
        "FreshRSS no ha confirmat els canvis.", "FreshRSS no ha confirmado los cambios."},
    ["A direct HTTPS address is required."] = {
        "S’espera una adreça HTTPS directa.", "Hace falta una dirección HTTPS directa."},
    ["The server blocked the request (HTTP 403). The password is not the problem. Check the proxy or firewall."] = {
        "El servidor ha bloquejat la petició (HTTP 403). No és cosa de la contrasenya: revisa el proxy o el tallafoc.",
        "El servidor ha bloqueado la petición (HTTP 403). No es cosa de la contraseña: revisa el proxy o el cortafuegos."},
    ["FreshRSS does not accept the username or the API password (HTTP 401). Use the API password from your FreshRSS profile, not the one for the website."] = {
        "FreshRSS no accepta l’usuari o la contrasenya de l’API (HTTP 401). Fes servir la contrasenya de l’API del teu perfil de FreshRSS, no la de la web.",
        "FreshRSS no acepta el usuario o la contraseña de la API (HTTP 401). Usa la contraseña de la API de tu perfil de FreshRSS, no la de la web."},
    ["FreshRSS did not accept the session (HTTP 401). Connect again."] = {
        "FreshRSS no ha acceptat la sessió (HTTP 401). Torna a connectar-te.",
        "FreshRSS no ha aceptado la sesión (HTTP 401). Vuelve a conectarte."},
    ["The download failed. Check the network, the certificate and the address."] = {
        "No s’ha pogut descarregar. Revisa la xarxa, el certificat i l’adreça.",
        "No se ha podido descargar. Revisa la red, el certificado y la dirección."},
}

local columns = {ca=1, es=2}
M.texts = texts
M.names = {ca="Català", es="Castellano", en="English"}
M.choice = nil -- "ca", "es", "en", or nil to follow KOReader

function M.language()
    if M.choice and M.names[M.choice] then return M.choice end
    local system = G_reader_settings and G_reader_settings:readSetting("language") or "en"
    system = tostring(system):sub(1, 2)
    return columns[system] and system or "en"
end

-- tr("Next: %s", title) translates the text and fills it in.
return setmetatable(M, {__call=function(_, text, ...)
    local column = columns[M.language()]
    local result = column and texts[text] and texts[text][column] or text
    if select("#", ...) > 0 then return result:format(...) end
    return result
end})
