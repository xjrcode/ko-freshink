-- Use KOReader's bundled CA store. Some releases of LuaSec check the
-- certificate chain but not the DNS name, so verify both before sending HTTP.
local http = require("socket.http")
local https = require("ssl.https")
local url = require("socket.url")
local ltn12 = require("ltn12")
local socketutil = require("socketutil")
local tr = require("kfr_i18n")
local M = {}

local function matches(host, cert)
    local names = (cert:extensions() or {})["2.5.29.17"] or {}
    if host:match("^%d+%.%d+%.%d+%.%d+$") then
        for _, ip in ipairs(names.iPAddress or {}) do
            if ip == host then return true end
        end
        return false
    end
    for _, name in ipairs(names.dNSName or {}) do
        name = name:lower()
        if name == host or (name:sub(1,2) == "*." and name:sub(3) == host:match("^[^.]+%.(.+)$")) then
            return true
        end
    end
    return false
end

-- With plain, the address may also go without HTTPS.
function M.valid(address, plain)
    if type(address) ~= "string" or address:find("[%c%s\\]") then return false end
    local u = url.parse(address)
    return u and (u.scheme == "https" or plain and u.scheme == "http") and u.host and u.host:match("^[%w.-]+$")
        and not u.userinfo and not u.user and not u.fragment
end

-- The address of a page to read, with HTTPS even if the feed is older than that, or nil.
function M.secure(address)
    address = type(address) == "string" and address:gsub("#.*", ""):gsub("^http://", "https://") or nil
    return M.valid(address) and address or nil
end

local function send(address, token, form, limit, agent)
    -- Only the API of the user's server, which the user accepted, may go without HTTPS.
    assert(M.valid(address, token or form) and not http.PROXY, tr("A direct HTTPS address is required."))
    local host = url.parse(address).host:lower()
    local factory = https.tcp{verify="peer", cafile="data/ca-bundle.crt"}
    local function create()
        local conn = factory()
        local connect = conn.connect
        function conn:connect(server, port)
            if server:lower() ~= host then return nil, "Wrong host" end
            local ok, err = connect(self, server, port)
            if not ok then return nil, err end
            local cert = self.sock:getpeercertificate()
            if not cert or not matches(host, cert) then
                self:close()
                return nil, "Wrong certificate"
            end
            return 1
        end
        return conn
    end
    local headers = {["accept-encoding"]="identity", ["user-agent"]=agent or "KOFreshInk/1.0 KOReader"}
    if token then
        assert(not token:find("%c"))
        headers.authorization = "GoogleLogin auth=" .. token
    end
    if form then
        headers["content-type"] = "application/x-www-form-urlencoded"
        headers["content-length"] = tostring(#form)
    end
    local chunks, bytes = {}, 0
    local old_block, old_total = socketutil.block_timeout, socketutil.total_timeout
    socketutil:set_timeout(10, 30)
    local ok, result, status, answer = pcall(http.request, {
        url=address, redirect=false, create=M.valid(address) and create or nil, headers=headers,
        method=form and "POST" or "GET", source=form and ltn12.source.string(form),
        sink=function(chunk)
            if chunk then
                bytes = bytes + #chunk
                if bytes > (limit or 8*1024*1024) then return nil, "Response too large" end
                chunks[#chunks+1] = chunk
            end
            return 1
        end,
    })
    socketutil:set_timeout(old_block, old_total)
    return ok and result and status, table.concat(chunks), answer or {}
end

local function failed(status)
    error(tr("The download failed. Check the network, the certificate and the address.") ..
        (type(status) == "number" and " HTTP " .. status or ""), 0)
end

function M.request(address, token, form, limit)
    local status, body = send(address, token, form, limit)
    -- A proxy or firewall answers 403. FreshRSS answers 401, for the login and for an expired session.
    if status == 403 and (token or form) then
        error(tr("The server blocked the request (HTTP 403). The password is not the problem. Check the proxy or firewall."), 0)
    elseif status == 401 and address:find("/accounts/ClientLogin", 1, true) then
        error(tr("FreshRSS does not accept the username or the API password (HTTP 401). Use the API password from your FreshRSS profile, not the one for the website."), 0)
    elseif status == 401 and token then
        error(tr("FreshRSS did not accept the session (HTTP 401). Connect again."), 0)
    end
    if status ~= 200 then failed(status) end
    return body
end

-- A web page, its final address and its charset. Follows redirections, always with HTTPS.
function M.page(address)
    for _ = 1, 6 do
        local status, body, answer = send(address, nil, nil, 5*1024*1024, "Mozilla/5.0 (compatible; KOFreshInk/1.0)")
        if status == 200 then
            return body, address, (answer["content-type"] or ""):match("[cC][hH][aA][rR][sS][eE][tT]%s*=%s*[\"']?([%w_-]+)")
        end
        local moved = (status == 301 or status == 302 or status == 303 or status == 307 or status == 308) and answer.location
        address = moved and M.secure(url.absolute(address, moved)) or failed(status)
    end
    failed()
end

return M
