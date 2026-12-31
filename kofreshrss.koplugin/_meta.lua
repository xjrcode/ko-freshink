local language = G_reader_settings and G_reader_settings:readSetting("language") or "en"
local descriptions = {
    ca = "Llegeix articles de FreshRSS en EPUB i sincronitza els llegits i els preferits.",
    es = "Lee artículos de FreshRSS en EPUB y sincroniza los leídos y los favoritos.",
}
return {
    fullname = "KO FreshInk",
    description = descriptions[tostring(language):sub(1, 2)]
        or "Reads FreshRSS articles as EPUB and syncs read and favorite states.",
    version = "1.2.0",
}
