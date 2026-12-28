-- SkinShare: un jugador elige uno de SUS addons de modelos y todos lo descargan y montan en partida.
AddCSLuaFile()
local VERSION = "0.15.2"
print("SkinShare v" .. VERSION)

-- config del server (replicada: el cliente la lee para el menú y para filtrar lo que monta)
local FLAGS = { FCVAR_ARCHIVE, FCVAR_REPLICATED, FCVAR_NOTIFY }
local CV = {
	enabled = CreateConVar("sv_skinshare_enabled", 1, FLAGS, "Allow SkinShare on this server", 0, 1),
	adminonly = CreateConVar("sv_skinshare_adminonly", 0, FLAGS, "Only admins can share skins", 0, 1),
	cooldown = CreateConVar("sv_skinshare_cooldown", 1, FLAGS, "Seconds between skin changes (admins skip it)", 0, 900),
	maxsize = CreateConVar("sv_skinshare_maxsize", 300, FLAGS, "Max size in MB of a shared addon", 1, 4096),
	gamemodes = CreateConVar("sv_skinshare_block_gamemodes", "", FLAGS, "Comma-separated gamemodes where SkinShare is off, e.g. murder,prop_hunt"),
	addons = CreateConVar("sv_skinshare_block_addons", "", FLAGS, "Comma-separated Workshop IDs that can't be shared"),
	priority = CreateConVar("sv_skinshare_priority", 1, FLAGS, "SkinShare skins win over other addons that force playermodels (Enhanced PlayerModel Selector)", 0, 1),
	hands = CreateConVar("sv_skinshare_hands", 0, FLAGS, "Let players use the viewmodel hands of a different playermodel. Off by default", 0, 1),
}

local function listed(cv, v)
	local l = "," .. cv:GetString():gsub("%s", ""):lower() .. ","
	return l:find("," .. tostring(v):lower() .. ",", 1, true) ~= nil
end

-- nil si el jugador puede usar SkinShare; si no, el motivo (clave de STRINGS).
-- Otros addons/gamemodes pueden bloquearlo: hook.Add("SkinShareCanUse", id, function(ply) return false end)
local function blocked(ply)
	if not CV.enabled:GetBool() or listed(CV.gamemodes, engine.ActiveGamemode()) or hook.Run("SkinShareCanUse", ply) == false then return "blockedOff" end
	if CV.adminonly:GetBool() and not ply:IsAdmin() then return "blockedAdmin" end
	if ply:GetNWBool("skinshare_banned") then return "blockedBan" end
end

-- archivos de un .gma (cabecera GMAD) sin montarlo
local function gmaFiles(f)
	f:Seek(0)
	if f:Read(4) ~= "GMAD" then return end
	local function str()
		local t = {}
		while true do
			local b = f:ReadByte()
			if not b or b == 0 then return table.concat(t) end
			t[#t + 1] = string.char(b)
		end
	end
	local ver = f:ReadByte()
	f:Skip(16) -- steamid + fecha
	if ver > 1 then while str() ~= "" do end end -- contenido requerido (sin uso)
	str() str() str() f:Skip(4) -- nombre, descripción, autor, versión
	local out = {}
	while true do
		local n = f:ReadULong()
		if not n or n == 0 or f:EndOfFile() then return out end
		out[#out + 1] = { path = str():lower(), size = f:ReadULong() }
		f:Skip(8) -- resto del tamaño (64 bits) + crc
	end
end

-- montados en esta sesión: volver a montarlos daría falso "reemplaza archivos"
SkinShareMounted = SkinShareMounted or {}

-- cb(ok). Cualquiera puede pedir una skin, así que no se monta un addon que pise archivos que ya
-- existen en el juego (packs que reemplazan texturas, sonidos o modelos base). Los addons a los que
-- estás suscrito ya están montados por el juego y no se revisan.
-- últimos eventos, para el reporte de errores del menú (cliente) o la consola del server
SkinShareLog = SkinShareLog or {}
local function slog(msg)
	print("[SkinShare] " .. msg)
	table.insert(SkinShareLog, os.date("%H:%M:%S ") .. msg)
	if #SkinShareLog > 80 then table.remove(SkinShareLog, 1) end
end

local function download(wsid, cb)
	if SkinShareMounted[wsid] then return cb(true) end
	steamworks.DownloadUGC(wsid, function(path, f)
		if not path then slog("download failed: " .. wsid) return cb(false) end
		if not (steamworks.IsSubscribed and steamworks.IsSubscribed(wsid)) then
			local own = not f
			f = f or file.Open(path, "rb", "GAME")
			local list = f and gmaFiles(f)
			if own and f then f:Close() end
			if not list then slog("can't read " .. path) return cb(false) end
			-- Lo montado sigue montado al cambiar de mapa o reconectarse, pero SkinShareMounted se vacía: si ya están
			-- todos los archivos con el mismo tamaño, es el mismo addon y no hay nada que montar (ni que reemplazar).
			-- Si solo son algunos tampoco reemplaza nada: muchas skins traen el mismo materials/shared/normal.vtf
			local total, same, found = 0, 0
			for _, e in ipairs(list) do
				if not e.path:find("^lua/") then
					total = total + 1
					if file.Exists(e.path, "GAME") then
						if file.Size(e.path, "GAME") == e.size then same = same + 1 else found = found or e.path end
					end
				end
			end
			if total > 0 and same == total then
				slog("already mounted " .. wsid)
				SkinShareMounted[wsid] = true
				return cb(true)
			end
			if found then
				slog("not mounting " .. wsid .. ", it would replace " .. found)
				return cb(false)
			end
		end
		local ok = game.MountGMA(path)
		slog((ok and "mounted " or "mount failed: ") .. wsid)
		SkinShareMounted[wsid] = ok or nil
		cb(ok)
	end)
end

-- nil si se puede compartir; si no, el motivo (clave de STRINGS)
local function rejected(info, wsid)
	if listed(CV.addons, wsid) then return "whyBlocked" end
	if not info or info.error then return "whyMissing" end
	if (tonumber(info.size) or 0) > CV.maxsize:GetInt() * 1048576 then return "whySize" end
end

-- cb(ok): también se llama cuando no se pudo, para que el cliente le avise al server y no lo espere 60 s
local function mount(wsid, cb)
	if wsid == "0" then return cb(true) end -- modelo del juego base, todos lo tienen
	if listed(CV.addons, wsid) then slog("blocked by server: " .. wsid) return cb(false) end
	-- el juego ya lo montó (y sus Required items): sin límite de tamaño ni descargas. Estar suscrito no basta: si
	-- está desactivado (p. ej. por un preset de addons) o todavía se está bajando, sigue abajo y se monta.
	for _, a in ipairs(engine.GetAddons()) do
		if a.mounted and tostring(a.wsid) == wsid then return cb(true) end
	end
	local function main() download(wsid, cb) end
	if not steamworks.FileInfo then return main() end
	steamworks.FileInfo(wsid, function(info)
		local why = rejected(info, wsid)
		if why then
			slog("not mounting " .. wsid .. ": " .. why .. " (" .. math.Round((tonumber(info and info.size) or 0) / 1048576) .. " MB)")
			return cb(false)
		end
		-- "Required items" del addon (p. ej. un Texture Pack aparte): se montan antes que el modelo,
		-- con la lista de bloqueados y compartiendo el tamaño máximo. Solo un nivel.
		local kids = info.children or {}
		local function step(i, budget)
			local c = kids[i] and tostring(kids[i])
			if not c then return main() end
			if listed(CV.addons, c) then return step(i + 1, budget) end
			steamworks.FileInfo(c, function(ci)
				local size = ci and tonumber(ci.size) or 0
				if not ci or ci.error or size > budget then
					slog("skipping required item " .. c .. " of " .. wsid .. " (" .. math.Round(size / 1048576) .. " MB)")
					return step(i + 1, budget)
				end
				download(c, function() step(i + 1, budget - size) end)
			end)
		end
		step(1, CV.maxsize:GetInt() * 1048576 - (tonumber(info.size) or 0))
	end)
end

-- "0 2 1" -> {[0]=0, [1]=2, [2]=1}
local function nums(str)
	local t, i = {}, 0
	for v in (str or ""):gmatch("%-?[%d%.]+") do t[i] = tonumber(v) or 0 i = i + 1 end
	return t
end

local MDL = "^models/[%w_%-%./ ]+%.mdl$" -- con espacios: "models/kuge/private military contractor/..."

if SERVER then
	util.AddNetworkString("skinshare")
	util.AddNetworkString("skinshare_ack")
	util.AddNetworkString("skinshare_log")
	-- un dedicado no trae steamworks.DownloadUGC (solo cliente); el módulo gmsv_workshop se lo agrega
	if game.IsDedicated() and not (steamworks and steamworks.DownloadUGC) and util.IsBinaryModuleInstalled("workshop") then
		pcall(require, "workshop")
	end
	-- prueba: en 1 ninguna skin toca el modelo del server, como en un dedicado que no tiene el addon
	local visualOnly = CreateConVar("sv_skinshare_visualonly", 0, FCVAR_NONE, "Skins are only drawn by clients, the server keeps the gamemode's model (what a dedicated server without the addon does)", 0, 1)
	-- al log del server y al del jugador (sale en su reporte de errores)
	local function tell(ply, msg)
		slog(msg)
		if not IsValid(ply) then return end
		net.Start("skinshare_log") net.WriteString(msg) net.Send(ply)
	end
	-- global para que sobreviva si el Lua se recarga en caliente (si no, todos vuelven al modelo default)
	SkinShareSkins = SkinShareSkins or {}
	local skins = SkinShareSkins -- [steamid64] = {wsid, mdl, arms, skin, bg, flex, col, wcol, waiting, ready}

	local function send(ply, s, to)
		net.Start("skinshare")
		-- UserID y no la entidad: a quien va entrando o está lejos ese jugador todavía no le existe y llegaría NULL
		net.WriteUInt(ply:UserID(), 16) net.WriteString(s.wsid) net.WriteString(s.mdl) net.WriteBool(s.visual or false)
		if s.visual then net.WriteUInt(s.skin, 8) net.WriteString(s.bg) end -- solo visual: lo pone cada cliente
		if to then net.Send(to) else net.Broadcast() end
	end

	local function look(ply, s)
		ply:SetSkin(math.min(s.skin, ply:SkinCount() - 1))
		for i, v in pairs(nums(s.bg)) do ply:SetBodygroup(i, v) end
		for i, v in pairs(nums(s.flex)) do ply:SetFlexWeight(i, math.Clamp(v, -1, 1)) end
	end

	-- solo se reemplazan playermodels: así Prop Hunt y similares pueden seguir volviéndote un prop
	local function isPlayerModel(m)
		m = m:lower()
		if m:find("/player/", 1, true) then return true end
		for _, v in pairs(player_manager.AllValidModels()) do
			if v:lower() == m then return true end
		end
	end
	local function active(ply)
		local s = skins[ply:SteamID64()]
		return s and s.ready and not s.visual and file.Exists(s.mdl, "GAME") and s
	end

	-- forzar: cualquier SetModel del gamemode (TTT, etc.) se cambia por la skin elegida
	local meta = FindMetaTable("Player")
	-- SetModel vive en Entity, no en Player
	meta.SkinShareRawSetModel = meta.SkinShareRawSetModel or FindMetaTable("Entity").SetModel
	local inside -- jugador al que se le está pidiendo el modelo al otro addon
	local function setModel(self, m)
		local s = active(self)
		local skin = s and isstring(m) and (m == s.mdl or isPlayerModel(m))
		if skin and CV.priority:GetBool() then
			meta.SkinShareRawSetModel(self, s.mdl)
		else
			-- sin skin, o sin prioridad (si el otro addon fuerza su modelo, gana él). Enhanced PlayerModel Selector
			-- guarda la nuestra como la "original" y nos la devuelve: esa segunda vez va directo al juego, si no se
			-- llaman sin fin y el jugador se queda sin modelo. pcall: con un error suyo quedaría marcado para siempre.
			local other, was = inside ~= self and meta.SkinShareOther or meta.SkinShareRawSetModel, inside
			inside = self
			local ok, err = pcall(other, self, skin and s.mdl or m)
			inside = was
			if not ok then ErrorNoHaltWithStack(err) end
		end
		if skin and self:GetModel():lower() == s.mdl:lower() then look(self, s) end
	end
	-- Enhanced PlayerModel Selector (force) también reemplaza Player.SetModel y lo vuelve a poner cuando
	-- cambia su convar: nos ponemos encima otra vez y le pasamos a él lo que no es nuestra skin
	local function wrap()
		local cur = rawget(meta, "SetModel")
		if cur == setModel then return end
		if cur ~= meta.SkinShareSetModel then meta.SkinShareOther = cur end -- la de antes de un hot reload no cuenta
		meta.SkinShareSetModel, meta.SetModel = setModel, setModel
	end
	wrap()
	timer.Create("skinshare_wrap", 1, 0, wrap)

	local function apply(ply)
		local v = skins[ply:SteamID64()]
		if v and v.visual and v.ready then -- solo visual: el modelo lo pone cada cliente, aquí solo los colores
			ply:SetPlayerColor(v.col) ply:SetWeaponColor(v.wcol)
			return true
		end
		local s = active(ply)
		if not s then return end
		ply:SetModel(s.mdl)
		ply:SetPlayerColor(s.col)
		ply:SetWeaponColor(s.wcol)
		if ply.SetupHands then ply:SetupHands() end
		return true
	end

	-- manos: el cliente manda las de su skin (el Lua que las registra no corre aquí).
	-- Con el hook sirve también cuando el gamemode rearma las manos (respawn, ronda nueva).
	hook.Add("PlayerSetHandsModel", "skinshare", function(ply, ent)
		local s = active(ply)
		if s and s.arms ~= "" and file.Exists(s.arms, "GAME") then
			-- skin y bodygroups como los registró el addon con AddValidHands (igual que el gamemode base)
			ent:SetModel(s.arms) ent:SetSkin(s.armsMatch and ply:GetSkin() or s.armsSkin or 0) ent:SetBodyGroups(s.armsBody or "0000000")
			return true
		end
	end)

	-- vuelve a la skin y colores del gamemode
	local function strip(ply)
		if not skins[ply:SteamID64()] then return end
		skins[ply:SteamID64()] = nil
		timer.Remove("skinshare_" .. ply:SteamID64())
		-- cl_playercolor solo existe en Sandbox; antes del gamemode para que TTT ponga los suyos
		local pc, wc = ply:GetInfo("cl_playercolor"), ply:GetInfo("cl_weaponcolor")
		if pc ~= "" then ply:SetPlayerColor(Vector(pc)) end
		if wc ~= "" then ply:SetWeaponColor(Vector(wc)) end
		if ply:Alive() and GAMEMODE.PlayerSetModel then GAMEMODE:PlayerSetModel(ply) end
		if ply.SetupHands then ply:SetupHands() end
		send(ply, { wsid = "none", mdl = "" })
		ply:SetNWString("skinshare_wsid", "") ply:SetNWString("skinshare_mdl", "")
	end

	-- si un admin apaga SkinShare, bloquea el gamemode o un addon, se quitan al momento las skins afectadas
	local function recheck()
		for _, p in ipairs(player.GetAll()) do
			local s = skins[p:SteamID64()]
			if s and (blocked(p) or listed(CV.addons, s.wsid)) then strip(p) end
		end
	end
	for _, k in ipairs({ "enabled", "adminonly", "gamemodes", "addons" }) do
		cvars.AddChangeCallback(CV[k]:GetName(), function() timer.Simple(0, recheck) end, "skinshare")
	end

	local function color(v)
		return Vector(math.Clamp(v.x, 0, 1), math.Clamp(v.y, 0, 1), math.Clamp(v.z, 0, 1))
	end

	-- cada cliente avisa cuando ya montó la skin; si el server la pone antes, ese cliente la cachea como ERROR
	net.Receive("skinshare_ack", function(_, from)
		local owner, mdl = Player(net.ReadUInt(16)), net.ReadString()
		local s = IsValid(owner) and skins[owner:SteamID64()]
		if s and s.mdl == mdl then s.waiting[from] = nil end
	end)

	local function allMounted(s)
		for p in pairs(s.waiting) do
			if IsValid(p) and not p:IsBot() then return false end
		end
		return true
	end

	net.Receive("skinshare", function(_, ply)
		local wsid = net.ReadString()

		if wsid == "" then -- recién conectado: mándale las skins actuales
			for _, p in ipairs(player.GetAll()) do
				local s = skins[p:SteamID64()]
				if s then send(p, s, ply) end
			end
			return
		end

		if wsid == "none" then return strip(ply) end -- quitarse la skin siempre se puede
		local why = blocked(ply) or listed(CV.addons, wsid) and "whyBlocked"
		if why then return tell(ply, "server refused " .. wsid .. ": " .. why) end

		if (ply.skinshareNext or 0) > CurTime() then
			ply:ChatPrint("SkinShare: too fast, wait a moment and try again.")
			return
		end
		if not ply:IsAdmin() then ply.skinshareNext = CurTime() + CV.cooldown:GetFloat() end

		local mdl, arms, armsSkin, armsBody, armsMatch = net.ReadString(), net.ReadString(), net.ReadUInt(8), net.ReadString(), net.ReadBool()
		local skin, bg, flex = net.ReadUInt(8), net.ReadString(), net.ReadString()
		local col, wcol = color(net.ReadVector()), color(net.ReadVector())
		if not wsid:match("^%d+$") or not mdl:match(MDL) or mdl:find("..", 1, true) then return tell(ply, "server refused bad model path: " .. mdl) end
		if arms ~= "" and (not arms:match(MDL) or arms:find("..", 1, true)) then arms = "" end
		if #armsBody > 32 or not armsBody:match("^%d+$") then armsBody = "0000000" end
		if #bg > 255 or not bg:match("^[%d ]*$") then return end
		if #flex > 8192 or not flex:match("^[%d%.%- ]*$") then return end
		-- un dedicado sin gmsv_workshop no puede bajar del Workshop: si tampoco tiene el addon instalado, la skin
		-- queda solo visual. El server sigue con el modelo del gamemode (hitboxes y animaciones bien) y cada
		-- cliente dibuja el de la skin con su skin y bodygroups, y el dueño sus manos. Sin flexes.
		local canDownload = steamworks and steamworks.DownloadUGC
		local visual = visualOnly:GetBool() or game.IsDedicated() and not canDownload and not file.Exists(mdl, "GAME")
		if visual then tell(ply, "server doesn't have addon " .. wsid .. " and can't download it: skin is visual only (each player's game draws it)") end

		local s = { wsid = wsid, mdl = mdl, arms = arms, armsSkin = armsSkin, armsBody = armsBody, armsMatch = armsMatch,
			skin = skin, bg = bg, flex = flex, col = col, wcol = wcol, waiting = {}, visual = visual }
		for _, p in ipairs(player.GetAll()) do s.waiting[p] = true end
		skins[ply:SteamID64()] = s
		send(ply, s)
		ply:SetNWString("skinshare_wsid", wsid) ply:SetNWString("skinshare_mdl", mdl)
		-- los que se unan después la descargan mientras conectan
		if wsid ~= "0" then resource.AddWorkshop(wsid) end
		-- listen server: el cliente del host monta el GMA y comparte filesystem con el server
		if game.IsDedicated() and canDownload then mount(wsid, function() end) end

		-- se aplica cuando todos la montaron, o a los 60 s aunque alguien siga descargando
		local name = "skinshare_" .. ply:SteamID64()
		timer.Create(name, 1, 60, function()
			if not IsValid(ply) or skins[ply:SteamID64()] ~= s then return timer.Remove(name) end
			s.tries = (s.tries or 0) + 1
			if allMounted(s) or s.tries >= 60 then
				if not s.ready then
					local left = {}
					for p in pairs(s.waiting) do if IsValid(p) and not p:IsBot() then left[#left + 1] = p:UserID() end end
					tell(ply, "server applying " .. s.mdl .. (#left > 0 and " after 60 s, not mounted by userid " .. table.concat(left, ",") or ""))
				end
				s.ready = true
				if apply(ply) then return timer.Remove(name) end
				if s.tries >= 60 then tell(ply, "server can't find " .. s.mdl .. ", nobody gets this skin") end
			end
		end)
	end)

	-- después del gamemode (TTT/Sandbox ponen modelo y color en PlayerSpawn)
	hook.Add("PlayerSpawn", "skinshare", function(ply)
		timer.Simple(0, function() if IsValid(ply) then apply(ply) end end)
	end)

	-- TTT repone el color al empezar cada ronda sin respawnear (SpawnForRound)
	hook.Add("TTTPlayerSetColor", "skinshare", function(ply)
		local s = active(ply)
		if s then ply:SetPlayerColor(s.col) return true end
	end)

	-- en el server, antes que el gamemode: Murder reenvía el chat de los vivos y en el cliente nunca llega como chat normal
	hook.Add("PlayerSay", "skinshare", function(ply, text)
		local t = text:lower():Trim()
		if t == "!skin" or t == "/skin" then ply:ConCommand("skinshare") return "" end
	end)

	hook.Add("PlayerDisconnected", "skinshare", function(ply) skins[ply:SteamID64()] = nil end)

	-- baneo persistente (PData); el NWBool deja que el cliente explique por qué no puede
	hook.Add("PlayerInitialSpawn", "skinshare", function(ply)
		ply:SetNWBool("skinshare_banned", ply:GetPData("skinshare_banned") == "1")
	end)

	local function findPlayer(q)
		q = q:lower()
		if q == "" then return end
		for _, p in ipairs(player.GetAll()) do
			if p:SteamID64() == q or p:SteamID():lower() == q then return p end
		end
		for _, p in ipairs(player.GetAll()) do
			if p:Nick():lower():find(q, 1, true) then return p end
		end
	end

	-- skinshare_admin set <setting> <value> | strip|ban|unban <name|steamid> | blockaddon <wsid>
	-- desde la consola del server, RCON o un admin (el panel Admin del menú usa esto)
	concommand.Add("skinshare_admin", function(ply, _, args)
		if IsValid(ply) and not ply:IsAdmin() then return end
		local function say(msg) if IsValid(ply) then ply:ChatPrint("[SkinShare] " .. msg) else print("[SkinShare] " .. msg) end end
		local action, target, value = args[1] or "", args[2] or "", args[3] or ""
		if action == "set" then
			if CV[target] then CV[target]:SetString(value:sub(1, 1024)) end
		elseif action == "blockaddon" then
			if target:match("^%d+$") and not listed(CV.addons, target) then
				local cur = CV.addons:GetString()
				CV.addons:SetString(cur == "" and target or cur .. "," .. target)
			end
		elseif action == "strip" or action == "ban" or action == "unban" then
			local p = findPlayer(target)
			if not IsValid(p) then return say("player not found: " .. target) end
			if action ~= "strip" then
				local ban = action == "ban"
				if ban then p:SetPData("skinshare_banned", "1") else p:RemovePData("skinshare_banned") end
				p:SetNWBool("skinshare_banned", ban)
			end
			if action ~= "unban" then strip(p) end
			say(action .. ": " .. p:Nick())
		else
			say("usage: skinshare_admin set <setting> <value> | strip|ban|unban <name|steamid> | blockaddon <wsid>")
		end
	end)
	return
end

-- data/skinshare.json: { last = config, favs = { {name = ..., cfg = config}, ... } }
local DATA = "skinshare.json"
local function loadData()
	local d = util.JSONToTable(file.Read(DATA, "DATA") or "") or {}
	if not istable(d.favs) or d.favs[1] == nil then d.favs = {} end -- formato viejo (por nombre) se descarta
	return d
end
local function saveData(d) file.Write(DATA, util.TableToJSON(d, true)) end

local handsFor -- definida abajo
local chosenHands -- las manos de la última skin que elegí: en modo solo visual me las pongo yo
local pickedHands -- manos de OTRO modelo que elegí en el menú (c.hands); no se mandan: cada quien solo ve las suyas
local function choose(c)
	if c.wsid ~= "" then pickedHands = c.hands end
	net.Start("skinshare") net.WriteString(c.wsid)
	if c.mdl then
		-- las manos se buscan al compartir, no al guardar: los favoritos viejos también salen con las correctas
		local h = handsFor(c.mdl, c.wsid)
		chosenHands = h
		net.WriteString(c.mdl) net.WriteString(h.model) net.WriteUInt(math.Clamp(tonumber(h.skin) or 0, 0, 255), 8)
		net.WriteString(tostring(h.body or "")) net.WriteBool(h.matchBodySkin == true)
		net.WriteUInt(c.skin, 8) net.WriteString(c.bg) net.WriteString(c.flex)
		net.WriteVector(c.col) net.WriteVector(c.wcol)
	end
	net.SendToServer()
	slog("chose " .. c.wsid .. (c.mdl and " " .. c.mdl or ""))
end

local blockedMdl = {} -- [wsid] = mdl de las skins que bloqueaste en esta sesión, para su ícono
net.Receive("skinshare_log", function()
	local msg = net.ReadString()
	slog(msg)
	if msg:find("^server refused") or msg:find("^server can't") then chat.AddText(Color(255, 90, 90), "[SkinShare] ", color_white, msg) end
end)

-- Skins solo visuales: el server no tiene el addon y deja el modelo del gamemode, así que cada cliente le
-- pone al jugador el modelo, skin y bodygroups, y el dueño se pone sus manos. [UserID] = {mdl, skin, bg}
local visual = {}
local myHands, otherHands
-- vuelve al último modelo que mandó el server (él no lo reenvía porque para él no cambió)
local function restore(ent)
	if not IsValid(ent) or not ent.skinshareServerModel then return end
	ent:SetModel(ent.skinshareServerModel)
	ent.skinshareServerModel = nil
end
-- Prop Hunt y similares te vuelven un prop, y ese no se tapa. Por huesos y no con GetModel, que sigue diciendo el
-- último modelo puesto aquí aunque el server ya lo haya cambiado.
local function hasBody(ply) return IsValid(ply) and ply:LookupBone("ValveBiped.Bip01_Pelvis") end
local function setVisual(uid, v, hands)
	local ply = Player(uid)
	if visual[uid] and hasBody(ply) then restore(ply) end
	visual[uid] = v
	if not IsValid(ply) or ply ~= LocalPlayer() then return end
	restore(ply:GetHands())
	otherHands = hands
	local h = v and chosenHands
	myHands = h and h.model ~= "" and file.Exists(h.model, "GAME") and h or nil
end
local function dress(ply, v)
	if not hasBody(ply) then return end
	local cur = ply:GetModel() or ""
	-- si cambiaste de skin siendo un prop, GetModel todavía dice la anterior: esa no es la del server
	if cur:lower() ~= v.mdl:lower() and cur ~= ply.skinshareWorn then ply.skinshareServerModel = cur end
	ply.skinshareWorn = v.mdl
	ply:SetModel(v.mdl)
	ply:SetSkin(v.skin)
	for i, n in pairs(nums(v.bg)) do ply:SetBodygroup(i, n) end
end
-- El server manda su modelo otra vez cuando un jugador respawnea o vuelve a entrar al PVS. Se pone en cada
-- dibujado sin preguntar si ya lo tiene: tras un respawn GetModel dice que sí y se dibuja el del server.
hook.Add("PrePlayerDraw", "skinshare", function(ply)
	local v = visual[ply:UserID()]
	if v then dress(ply, v) end
end)
-- A los demás también antes de dibujar: si otro addon devuelve algo en su PrePlayerDraw, el de arriba no corre
hook.Add("Think", "skinshare", function()
	for uid, v in pairs(visual) do
		local ply = Player(uid)
		if IsValid(ply) and ply ~= LocalPlayer() and not ply:IsDormant() then dress(ply, v) end
	end
end)
-- A ti mismo la predicción te devuelve el modelo del server en cada tick, y cambiarlo ya al dibujar no
-- alcanza (se veía un instante y volvía al default): se pone dentro de la predicción, como hace Outfitter.
local function dressMe(ply)
	local v = ply == LocalPlayer() and visual[ply:UserID()]
	if v then dress(ply, v) end
end
hook.Add("PlayerTick", "skinshare", dressMe)
hook.Add("PlayerPostThink", "skinshare", dressMe)
-- Al morir, el cuerpo es otra entidad con el modelo del server. Se tapa con la skin siguiéndole los huesos:
-- cambiarle el modelo a un ragdoll ya creado lo deforma si los huesos no son los mismos.
-- ponytail: solo el cuerpo normal del juego; los que crea el gamemode en el server (TTT) quedan con su modelo.
hook.Add("CreateClientsideRagdoll", "skinshare", function(ply, rag)
	local v = ply:IsPlayer() and visual[ply:UserID()]
	local body = v and ClientsideModel(v.mdl)
	if not IsValid(body) then return end
	body:SetSkin(v.skin)
	for i, n in pairs(nums(v.bg)) do body:SetBodygroup(i, n) end
	local col = ply:GetPlayerColor()
	body.GetPlayerColor = function() return col end
	body:SetPos(rag:GetPos())
	body:SetParent(rag)
	body:AddEffects(EF_BONEMERGE)
	rag.RenderOverride = function() end
	rag:CallOnRemove("skinshare", function() if IsValid(body) then body:Remove() end end)
end)
-- También en cada dibujado: al respawnear el server crea otras manos, y tras ponerles el modelo una vez
-- GetModel devolvía las de la skin mientras se dibujaban las default.
-- Se llama desde GAMEMODE y no con hook.Add: la función del gamemode corre después de todos los hooks, y otros
-- addons (Outfitter) también ponen manos ahí; con hook.Add ganaba uno u otro según el nombre.
local function dressHands(hands)
	local h = otherHands and CV.hands:GetBool() and file.Exists(otherHands.model, "GAME") and otherHands or myHands
	if not h then return restore(hands) end -- el admin quitó el permiso: vuelven las del server
	local cur = hands:GetModel() or ""
	if cur:lower() ~= h.model:lower() then hands.skinshareServerModel = cur end
	hands:SetModel(h.model)
	hands:SetSkin(h.matchBodySkin and LocalPlayer():GetSkin() or tonumber(h.skin) or 0)
	hands:SetBodyGroups(tostring(h.body or "0000000"))
end

local latest = {} -- [UserID] = último aviso: si una skin vieja termina de bajar después de la nueva, no la pisa
net.Receive("skinshare", function()
	local uid, wsid, mdl, vis = net.ReadUInt(16), net.ReadString(), net.ReadString(), net.ReadBool()
	local turn = {}
	latest[uid] = turn
	if wsid == "none" then return setVisual(uid) end
	local v = vis and { mdl = mdl, skin = net.ReadUInt(8), bg = net.ReadString() }
	mount(wsid, function(ok)
		slog((ok and "ready " or "can't mount ") .. wsid .. " " .. mdl .. " for userid " .. uid .. (vis and " (visual only)" or ""))
		-- se avisa aunque no se pudo montar: el server no espera 60 s a quien nunca la va a tener
		net.Start("skinshare_ack") net.WriteUInt(uid, 16) net.WriteString(mdl) net.SendToServer()
		if latest[uid] ~= turn then return end
		ok = ok and file.Exists(mdl, "GAME")
		setVisual(uid, ok and v or nil, ok and pickedHands or nil)
		-- solo se refresca un modelo que el server YA puso (quedó en ERROR mientras se montaba). Ponerlo antes
		-- hacía que los demás vieran la skin y el dueño no: a él la predicción le devuelve el modelo del server.
		local ply = Player(uid)
		if ok and not vis and IsValid(ply) and (ply:GetModel() or ""):lower() == mdl:lower() then ply:SetModel(mdl) end
	end)
end)

hook.Add("InitPostEntity", "skinshare", function()
	local old = GAMEMODE.PreDrawPlayerHands
	function GAMEMODE:PreDrawPlayerHands(hands, ...)
		if IsValid(hands) then dressHands(hands) end
		if old then return old(self, hands, ...) end
	end
	choose({ wsid = "" })
	local last = loadData().last -- vuelve a ponerte tu última skin al entrar
	if last and last.mdl then choose(last) end
end)

-- mismo truco que duplicator.FigureOutRequiredAddons
local function addonFor(mdl)
	for _, a in ipairs(engine.GetAddons()) do
		if a.mounted and file.Exists(mdl, a.title) then return tostring(a.wsid) end
	end
	return "0"
end

-- En server ajeno el Lua de TUS addons no corre, pero sus archivos sí están montados: de ahí se leen los
-- AddValidModel / AddValidHands (los que traen los textos escritos tal cual, casi todos) para saber el
-- nombre, la categoría y las manos de cada modelo. Devuelve models[nombre] = {mdl, title, category} y hands[nombre].
local STR = "%s*[\"']([^\"']+)[\"']%s*"
local function parseLua(src, models, hands)
	src = src:gsub("%-%-[^\n]*", "") -- sin comentarios de línea
	local function path(m) return (m:lower():gsub("\\+", "/")) end
	for name, mdl, rest in src:gmatch("AddValidModel%s*%(" .. STR .. "," .. STR .. "([^\n]*)") do
		local title, more = rest:match("^," .. STR .. "(.*)")
		models[name] = { mdl = path(mdl), title = title or name, category = more and more:match("^," .. STR) }
	end
	for name, arms, rest in src:gmatch("AddValidHands%s*%(" .. STR .. "," .. STR .. "([^\n]*)") do
		local skin, body, match = rest:match("^,%s*(%d+)%s*,?%s*[\"']?(%d*)[\"']?%s*,?%s*(%a*)")
		hands[name] = { model = path(arms), skin = tonumber(skin) or 0, body = body and body ~= "" and body or "0000000", matchBodySkin = match == "true" }
	end
end

local luaCache -- [mdl] = { title, category, hands }
local function luaModels(fresh)
	if luaCache and not fresh then return luaCache end
	local models, hands = {}, {}
	-- ponytail: lee todos los lua/autorun/*.lua montados una vez por sesión (y al reescanear); si con cientos
	-- de addons se siente el tirón, leer solo los del addon del modelo (file.Find con a.title)
	for _, f in ipairs(file.Find("lua/autorun/*.lua", "GAME") or {}) do
		local src = file.Read("lua/autorun/" .. f, "GAME")
		if src and src:find("AddValidModel", 1, true) then parseLua(src, models, hands) end
	end
	luaCache = {}
	for name, m in pairs(models) do luaCache[m.mdl] = { title = m.title, category = m.category, hands = hands[name] } end
	return luaCache
end

-- manos del viewmodel de una skin: { model, skin, body, matchBodySkin }; model "" = las del gamemode
local CITIZEN = "models/weapons/c_arms_citizen.mdl"
function handsFor(mdl, wsid)
	-- 1) registradas: el Lua del addon corrió aquí (eres el host, o el server también lo tiene)
	local h = player_manager.TranslatePlayerHands(player_manager.TranslateToPlayerModelName(mdl))
	if tostring(h.model):lower() ~= CITIZEN then return h end
	-- 2) leídas del Lua del addon
	h = luaModels()[mdl]
	if h and h.hands and file.Exists(h.hands.model, "GAME") then return h.hands end
	-- 3) adivinadas por nombre: <modelo>_arms.mdl o c_arms*.mdl de su mismo addon
	local arms = string.StripExtension(mdl) .. "_arms.mdl"
	if not file.Exists(arms, "GAME") then
		arms = ""
		for _, a in ipairs(engine.GetAddons()) do
			if tostring(a.wsid) == wsid then
				local dir = string.GetPathFromFilename(mdl)
				local found = file.Find(dir .. "c_arms*.mdl", a.title)
				arms = found and found[1] and (dir .. found[1]):lower() or ""
				break
			end
		end
	end
	return { model = arms, skin = 0, body = "0000000" }
end

-- Un playermodel incluye las animaciones de jugador (models/m_anm.mdl, f_anm o z_anm); brazos y props no.
local isPM = {} -- caché por sesión
local function isPlayerModel(p)
	if isPM[p] == nil then
		local fh = file.Open(p, "rb", "GAME")
		-- ponytail: lee el .mdl entero; la primera vez tarda si hay packs con miles de props
		local data = fh and fh:Size() > 0 and fh:Read(fh:Size()) or ""
		if fh then fh:Close() end
		isPM[p] = data:lower():find("models/[mfz]_anm%.mdl") ~= nil
	end
	return isPM[p]
end

-- En server ajeno el cliente no corre el Lua de SUS addons, así que sus playermodels no se registran
-- en player_manager. Se buscan los .mdl directamente en sus addons montados.
local cats = {} -- [mdl] = categoría; la llena allModels()
local function findModels(dir, path, out)
	local files, dirs = file.Find(dir .. "*", path)
	for _, f in ipairs(files or {}) do
		local p = (dir .. f):lower()
		if p:sub(-4) == ".mdl" and isPlayerModel(p) then
			out[p] = path .. " / " .. string.StripExtension(f)
			cats[p] = path
		end
	end
	for _, d in ipairs(dirs or {}) do findModels(dir .. d .. "/", path, out) end
end

-- categorías como el selector de Sandbox (4º argumento de AddValidModel); si el addon no puso una, el nombre del addon
local OTHER = "#spawnmenu.category.other"
local function allModels()
	local list = {} -- [mdl] = nombre
	for _, a in ipairs(engine.GetAddons()) do
		if a.mounted and (a.models or 1) > 0 then findModels("models/", a.title, list) end
	end
	for name, info in pairs(player_manager.GetAllPlayerModels()) do
		local m = info.model:lower()
		list[m] = name
		cats[m] = language.GetPhrase(info.category ~= OTHER and info.category or cats[m] or OTHER)
	end
	return list
end

concommand.Add("skinshare_debug", function()
	print("SkinShare v" .. VERSION)
	for _, a in ipairs(engine.GetAddons()) do
		local f, d = file.Find("models/*", a.title)
		if #(f or {}) + #(d or {}) > 0 then print(a.mounted, a.wsid, a.models, #f + #d, a.title) end
	end
	-- autoprueba del lector de Lua: siendo host (ahí el Lua de tus addons sí corrió) lo leído tiene que
	-- coincidir con lo registrado en player_manager
	local info, n, withHands, bad, unseen = luaModels(true), 0, 0, 0, 0
	for _, i in pairs(info) do n = n + 1 if i.hands then withHands = withHands + 1 end end
	for name, m in pairs(player_manager.AllValidModels()) do
		local real, got = player_manager.TranslatePlayerHands(name), info[m:lower()]
		if tostring(real.model):lower() ~= CITIZEN then
			if not got then
				unseen = unseen + 1
			elseif not got.hands or got.hands.model ~= real.model:lower() or got.hands.skin ~= real.skin or got.hands.body ~= tostring(real.body) then
				bad = bad + 1
				print("  hands mismatch: " .. name, real.model, real.skin, real.body, "read:", got.hands and got.hands.model, got.hands and got.hands.skin, got.hands and got.hands.body)
			end
		end
	end
	print(("lua scan: %d models, %d with hands | vs registered: %d mismatch, %d not in lua/autorun"):format(n, withHands, bad, unseen))
end)

local STRINGS = {
	search = "Search...", models = "Models", favorites = "Favorites", bodygroups = "Bodygroups",
	face = "Face", colors = "Colors", playercolor = "Player color", weaponcolor = "Weapon color (physgun, etc.)",
	delete = "Delete", load = "Load", favorite = "Favorite", namePrompt = "Name:", rename = "Rename",
	addFav = "Add to favorites", select = "Select", rebuild = "Rebuild icon", overwrite = "Overwrite with current", noFavs = "Right-click a model to add it here.",
	hint = "Drag: rotate   Wheel: zoom   Right-click: favorite",
	remove = "Remove skin", reset = "Reset", apply = "Use and share",
	applied = "Skin shared!", removed = "Skin removed",
	cantShare = "Other players can't download this skin: ", whyMissing = "the addon is private, hidden or doesn't exist.",
	whySize = "the addon is bigger than %d MB.",
	whyBlocked = "the server blocked this addon.", blockedOff = "SkinShare is disabled on this server or gamemode.",
	blockedAdmin = "Only admins can use SkinShare on this server.", blockedBan = "An admin turned off skins for you on this server.",
	copyPath = "Copy model path", rescan = "Rescan models", random = "Random model", noFavsRandom = "You have no favorites yet.",
	report = "Having problems? Copy an error report and open the Bug reports page",
	reportDone = "Error report copied! Paste it (Ctrl+V) in Bug reports on the Workshop page.",
	admin = "Admin", aPlayers = "Players", aBlocked = "Blocked skins", aServer = "Server",
	aStrip = "Remove their skin", aBlockSkin = "Block this skin for everyone", aBan = "Don't let them use skins", aUnban = "Let them use skins again",
	aUnblock = "Unblock", aNoSkin = "no skin", aBanned = "can't use skins",
	aPlayersHint = "Click a player to remove their skin, block that skin for everyone, or stop them from using skins.",
	aNoneBlocked = "No blocked skins. To block one, go to Players and click whoever is wearing it.",
	aBlockedHint = "Nobody can use these skins on this server.",
	aEnabled = "SkinShare enabled", aThisMode = "Enabled in this gamemode (%s)", aAdminOnly = "Only admins can use it",
	aOffIn = "Disabled in: %s", aCooldown = "Wait between changes (s)", aMaxSize = "Max addon size (MB)",
	aPriority = "Override other playermodel selectors", aPriorityHint = "If another addon forces playermodels (e.g. Enhanced PlayerModel Selector), SkinShare skins win. Players without a SkinShare skin keep the other addon's model.",
	useHands = "Use its hands", ownHands = "Back to the model's own hands", handsFrom = "Hands: %s", aHands = "Let players use another model's hands",
}
local function T(key) return STRINGS[key] end

local function warn(msg) chat.AddText(Color(255, 90, 90), "[SkinShare] ", color_white, msg) end

-- elegir y compartir una skin (menú, favoritos, aleatoria): avisa si el server no deja o si los demás no podrán bajarla
local function share(c)
	local why = blocked(LocalPlayer())
	if why then return warn(T(why)) end
	choose(c)
	if c.wsid ~= "0" and steamworks.FileInfo then
		steamworks.FileInfo(c.wsid, function(info)
			why = rejected(info, c.wsid)
			if why then warn(T("cantShare") .. T(why):format(CV.maxsize:GetInt())) end
		end)
	end
	return true
end

-- reporte para pegar en Bug reports del Workshop: versión, settings, skins de todos y el log
local BUGS = "https://steamcommunity.com/workshop/filedetails/discussion/3816842120/587314210897263174/"
local function report()
	local me, last = LocalPlayer(), loadData().last or {}
	local out = {
		"SkinShare v" .. VERSION .. " | GMod " .. VERSIONSTR .. " " .. BRANCH .. " " .. jit.arch
			.. " | " .. (system.IsLinux() and "Linux" or system.IsOSX() and "macOS" or "Windows"),
		"gamemode " .. engine.ActiveGamemode() .. " | map " .. game.GetMap() .. " | " .. (game.SinglePlayer() and "singleplayer" or "multiplayer")
			.. " | " .. player.GetCount() .. " players | " .. (me:IsAdmin() and "admin" or "not admin"),
		("settings: enabled %d adminonly %d cooldown %d maxsize %d priority %d | blocked gamemodes '%s' addons '%s'"):format(
			CV.enabled:GetInt(), CV.adminonly:GetInt(), CV.cooldown:GetInt(), CV.maxsize:GetInt(), CV.priority:GetInt(),
			CV.gamemodes:GetString(), CV.addons:GetString()),
		"my last skin: " .. tostring(last.wsid) .. " " .. tostring(last.mdl),
		"players (userid: shared skin -> model on screen):",
	}
	for _, p in ipairs(player.GetAll()) do
		out[#out + 1] = ("  %d%s: %s %s -> %s"):format(p:UserID(), p == me and " (me)" or "",
			p:GetNWString("skinshare_wsid", "-"), p:GetNWString("skinshare_mdl", ""), p:GetModel())
	end
	out[#out + 1] = "log:"
	for _, l in ipairs(SkinShareLog) do out[#out + 1] = "  " .. l end
	local text = table.concat(out, "\n")
	return #text > 7500 and text:sub(-7500) or text -- límite de un post en las discusiones de Steam
end

local function slider(parent, label, min, max, decimals, val, onChange)
	local s = parent:Add("DNumSlider")
	s:Dock(TOP) s:SetText(label) s:SetDark(true) s:SetDecimals(decimals) s:SetMinMax(min, max) s:SetValue(val)
	s.OnValueChanged = function(_, v) onChange(decimals == 0 and math.Round(v) or v) end
	return s
end

-- skin plano oscuro para toda la ventana (botones, pestañas, sliders, scroll, menús).
local ACCENT, ACCENT_HI = Color(60, 150, 245), Color(90, 175, 255)
local BG, BG_PREVIEW = Color(24, 26, 31), Color(36, 39, 46)
local SURFACE, SURFACE_HI, SURFACE_LO = Color(44, 47, 55), Color(58, 62, 72), Color(32, 34, 40)
local TEXT, TEXT_DIM = Color(230, 232, 236), Color(150, 155, 165)

-- letra más grande que DermaDefault (13 px), se ve mejor en pantallas grandes
surface.CreateFont("SkinShare", { font = "Roboto", size = 17, weight = 500, extended = true })
surface.CreateFont("SkinShareBold", { font = "Roboto", size = 17, weight = 800, extended = true })
local FONTS = { DermaDefault = "SkinShare", DermaDefaultBold = "SkinShareBold" }
-- los controles de Derma traen DermaDefault de fábrica: se cambia en todos los hijos de la ventana
local function bigFonts(p)
	local font = p.GetFont and FONTS[p:GetFont() or ""]
	if font then p:SetFont(font) end
	for _, c in ipairs(p:GetChildren()) do bigFonts(c) end
end

local SKIN = { PrintName = "SkinShare", Author = "SkinShare", DermaVersion = 1 } -- DefineSkin hereda de Default
SKIN.colTextEntryText, SKIN.colTextEntryTextPlaceholder = TEXT, TEXT_DIM
SKIN.colTextEntryTextHighlight, SKIN.colTextEntryTextCursor = ACCENT, TEXT
SKIN.colNumSliderNotch = Color(255, 255, 255, 40)
local function states(n, h, d, x) return { Normal = n, Hover = h, Down = d, Disabled = x } end
SKIN.Colours = {
	Window = { TitleActive = TEXT, TitleInactive = TEXT_DIM },
	Button = states(TEXT, color_white, color_white, Color(110, 114, 122)),
	Tab = { Active = states(color_white, color_white, color_white, TEXT_DIM), Inactive = states(TEXT_DIM, TEXT, TEXT, Color(90, 94, 102)) },
	Label = { Default = TEXT, Bright = color_white, Dark = TEXT, Highlight = ACCENT_HI },
}
setmetatable(SKIN.Colours, { __index = function(_, k) return derma.GetNamedSkin("Default").Colours[k] end })

function SKIN:PaintFrame(_, w, h)
	draw.RoundedBox(8, 0, 0, w, h, BG)
	draw.RoundedBoxEx(8, 0, 0, w, 24, Color(16, 17, 21), true, true)
	surface.SetDrawColor(ACCENT) surface.DrawRect(0, 24, w, 2)
end
function SKIN:PaintPanel(p, w, h) if p.m_bBackground then draw.RoundedBox(6, 0, 0, w, h, SURFACE_LO) end end
function SKIN:PaintButton(p, w, h)
	if not p.m_bBackground then return end
	draw.RoundedBox(4, 0, 0, w, h, not p:IsEnabled() and SURFACE_LO or p.Depressed and SURFACE_LO or p.Hovered and SURFACE_HI or SURFACE)
end
function SKIN:PaintWindowCloseButton(p, w, h)
	if p.Hovered then draw.RoundedBox(4, 4, 2, w - 8, h - 6, Color(200, 60, 60)) end
	draw.SimpleText("✕", "SkinShareBold", w / 2, h / 2 - 2, TEXT, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
end
function SKIN:PaintWindowMinimizeButton() end
function SKIN:PaintWindowMaximizeButton() end
function SKIN:PaintPropertySheet(p, w, h)
	local tab = p:GetActiveTab()
	local y = tab and tab:GetTall() - 8 or 0
	draw.RoundedBox(6, 0, y, w, h - y, SURFACE_LO)
end
function SKIN:PaintTab(p, w, h)
	if p:IsActive() then
		draw.RoundedBoxEx(6, 0, 0, w, h - 8, SURFACE_LO, true, true)
		surface.SetDrawColor(ACCENT) surface.DrawRect(4, 0, w - 8, 2)
	elseif p.Hovered then
		draw.RoundedBoxEx(6, 0, 2, w, h - 10, SURFACE, true, true)
	end
end
function SKIN:PaintTextEntry(p, w, h)
	if p.m_bBackground then
		draw.RoundedBox(4, 0, 0, w, h, p:HasFocus() and ACCENT or SURFACE_HI)
		draw.RoundedBox(4, 1, 1, w - 2, h - 2, SURFACE)
	end
	local empty = p:GetText() == ""
	if empty and (p:GetPlaceholderText() or "") ~= "" then
		p:SetText(p:GetPlaceholderText())
		p:DrawTextEntryText(p:GetPlaceholderColor(), p:GetHighlightColor(), p:GetCursorColor())
		p:SetText("")
	else
		p:DrawTextEntryText(p:GetTextColor(), p:GetHighlightColor(), p:GetCursorColor())
	end
end
function SKIN:PaintVScrollBar(_, w, h) draw.RoundedBox(4, w / 2 - 3, 0, 6, h, SURFACE_LO) end
function SKIN:PaintScrollBarGrip(p, w, h) draw.RoundedBox(4, w / 2 - 3, 0, 6, h, (p.Hovered or p.Depressed) and ACCENT or SURFACE_HI) end
function SKIN:PaintButtonUp() end
function SKIN:PaintButtonDown() end
function SKIN:PaintNumSlider(_, w, h) draw.RoundedBox(2, 8, h / 2 - 2, w - 16, 4, SURFACE_HI) end
function SKIN:PaintSliderKnob(p, w, h)
	draw.RoundedBox(w / 2, 1, 1, w - 2, h - 2, (p.Hovered or p.Depressed) and ACCENT_HI or ACCENT)
end
function SKIN:PaintCheckBox(p, w, h)
	draw.RoundedBox(4, 0, 0, w, h, SURFACE_HI)
	if p:GetChecked() then draw.RoundedBox(3, 3, 3, w - 6, h - 6, ACCENT) end
end
function SKIN:PaintMenu(_, w, h) draw.RoundedBox(4, 0, 0, w, h, SURFACE) end
function SKIN:PaintMenuSpacer(_, w, h) surface.SetDrawColor(SURFACE_HI) surface.DrawRect(4, 0, w - 8, h) end
function SKIN:PaintMenuOption(p, w, h) if p.Hovered then draw.RoundedBox(4, 2, 1, w - 4, h - 2, ACCENT) end end
function SKIN:PaintTooltip(_, w, h) draw.RoundedBox(4, 0, 0, w, h, SURFACE_HI) end
derma.DefineSkin("SkinShare", "Flat dark", SKIN)

local function menu(options) -- { {text, icon, fn}, ... }; false = separador
	local m = DermaMenu()
	for _, o in ipairs(options) do
		if o then m:AddOption(o[1], o[3]):SetIcon(o[2]) else m:AddSpacer() end
	end
	m:SetSkin("SkinShare") m:Open()
end

local function button(parent, text, dock, onClick)
	local b = parent:Add("DButton")
	b:Dock(dock) b:DockMargin(2, 0, 2, 0) b:SetText(text) b.DoClick = onClick b:SetTextColor(TEXT)
	if dock ~= FILL then b:SetWide(110) end
	return b
end

-- interfaz al estilo Enhanced PlayerModel Selector: preview a la izquierda, pestañas a la derecha
concommand.Add("skinshare", function()
	local me = LocalPlayer()
	local why = blocked(me)
	if why and not me:IsAdmin() then return warn(T(why)) end -- el admin entra igual para poder reactivarlo
	local data = loadData()
	local f = vgui.Create("DFrame")
	f:SetSize(math.min(ScrW() - 16, 960), math.min(ScrH() - 16, 700)) f:Center()
	f:SetTitle("SkinShare v" .. VERSION) f:MakePopup()
	-- también los que se crean después (grilla, favoritos, admin); cada medio segundo es barato
	local nextFonts = 0
	f.Think = function(s)
		baseclass.Get("DFrame").Think(s)
		if RealTime() < nextFonts then return end
		nextFonts = RealTime() + 0.5
		bigFonts(s)
	end
	f:DockPadding(8, 32, 8, 8) f:SetSkin("SkinShare")

	local right = f:Add("DPanel")
	right:Dock(RIGHT) right:SetWide(f:GetWide() * 0.45) right:SetPaintBackground(false)
	local bar = right:Add("DPanel")
	bar:Dock(BOTTOM) bar:SetTall(34) bar:DockPadding(0, 4, 0, 0) bar:SetPaintBackground(false)
	local sheet = right:Add("DPropertySheet")
	sheet:Dock(FILL)

	-- Modelos
	local models = vgui.Create("DPanel")
	models:SetPaintBackground(false)
	local searchRow = models:Add("DPanel")
	searchRow:Dock(TOP) searchRow:DockMargin(0, 0, 0, 6) searchRow:SetTall(26) searchRow:SetPaintBackground(false)
	local rescan = searchRow:Add("DButton")
	rescan:Dock(RIGHT) rescan:DockMargin(4, 0, 0, 0) rescan:SetWide(26) rescan:SetText("") rescan:SetImage("icon16/arrow_refresh.png") rescan:SetTooltip(T("rescan"))
	local search = searchRow:Add("DTextEntry")
	search:Dock(FILL) search:SetPlaceholderText(T("search")) search:SetUpdateOnType(true)
	local scroll = models:Add("DScrollPanel")
	scroll:Dock(FILL)
	local grid = scroll:Add("DIconLayout")
	grid:Dock(TOP) grid:SetSpaceX(4) grid:SetSpaceY(4)
	sheet:AddSheet(T("models"), models, "icon16/user.png")

	-- Favoritos: cuadrícula como la de modelos, clic carga, clic derecho renombra/borra
	local favs = vgui.Create("DScrollPanel")
	local noFavs = favs:Add("DLabel")
	noFavs:Dock(TOP) noFavs:DockMargin(8, 8, 8, 0) noFavs:SetText(T("noFavs")) noFavs:SetDark(true)
	local favGrid = favs:Add("DIconLayout")
	favGrid:Dock(TOP) favGrid:DockMargin(4, 4, 4, 4) favGrid:SetSpaceX(4) favGrid:SetSpaceY(4)
	sheet:AddSheet(T("favorites"), favs, "icon16/star.png")

	-- Bodygroups, skin y caras
	local bgPanel = vgui.Create("DScrollPanel")
	bgPanel:DockPadding(8, 8, 8, 8)
	local bgTab = sheet:AddSheet(T("bodygroups"), bgPanel, "icon16/group.png").Tab
	local flexPanel = vgui.Create("DScrollPanel")
	flexPanel:DockPadding(8, 8, 8, 8)
	local flexTab = sheet:AddSheet(T("face"), flexPanel, "icon16/emoticon_wink.png").Tab

	-- Colores
	local colors = vgui.Create("DPanel")
	colors:SetPaintBackground(false)
	local function mixer(label, vec)
		local l = colors:Add("DLabel")
		l:Dock(TOP) l:DockMargin(8, 8, 8, 0) l:SetText(label) l:SetDark(true)
		local m = colors:Add("DColorMixer")
		m:Dock(TOP) m:DockMargin(8, 4, 8, 0) m:SetTall(180) m:SetAlphaBar(false) m:SetPalette(false) m:SetVector(vec)
		return m
	end
	local pcol = mixer(T("playercolor"), me:GetPlayerColor())
	local wcol = mixer(T("weaponcolor"), me:GetWeaponColor())
	sheet:AddSheet(T("colors"), colors, "icon16/color_wheel.png")

	-- Admin: tarjetas con acciones a la vista; todo pasa por skinshare_admin, que el server valida
	if me:IsAdmin() then
		-- subpestañas: para agregar otra, un DScrollPanel más aquí y su parte en build()
		local sub = vgui.Create("DPropertySheet")
		local tabs = { players = vgui.Create("DScrollPanel"), blocked = vgui.Create("DScrollPanel"), server = vgui.Create("DScrollPanel") }
		sub:AddSheet(T("aPlayers"), tabs.players, "icon16/group.png")
		sub:AddSheet(T("aBlocked"), tabs.blocked, "icon16/shield.png")
		sub:AddSheet(T("aServer"), tabs.server, "icon16/cog.png")
		local adm -- pestaña que build() está llenando; los helpers de abajo agregan ahí
		local build
		local function later() timer.Simple(0.4, function() if IsValid(sub) then build() end end) end
		local function run(...) RunConsoleCommand("skinshare_admin", ...) later() end
		local function set(k, v) -- con espera: los sliders mandan un valor por tick
			timer.Create("skinshare_set_" .. k, 0.3, 1, function() RunConsoleCommand("skinshare_admin", "set", k, tostring(v)) end)
		end
		local function items(cv)
			local t = {}
			for v in cv:GetString():gmatch("[^,%s]+") do t[#t + 1] = v end
			return t
		end
		local function without(cv, v)
			local t = {}
			for _, x in ipairs(items(cv)) do if x:lower() ~= v:lower() then t[#t + 1] = x end end
			return table.concat(t, ",")
		end
		local function with(cv, v)
			local t = items(cv)
			t[#t + 1] = v
			return table.concat(t, ",")
		end

		local function hint(text)
			local l = adm:Add("DLabel")
			l:Dock(TOP) l:DockMargin(10, 8, 8, 4) l:SetText(text) l:SetTextColor(TEXT_DIM) l:SetWrap(true) l:SetAutoStretchVertical(true)
		end
		local function card(h)
			local c = adm:Add("DPanel")
			c:Dock(TOP) c:DockMargin(6, 6, 6, 0) c:SetTall(h) c:DockPadding(6, 6, 6, 6)
			c.Paint = function(_, w, hh) draw.RoundedBox(6, 0, 0, w, hh, SURFACE) end
			return c
		end
		local function modelIcon(c, mdl)
			local icon = c:Add("SpawnIcon")
			icon:Dock(LEFT) icon:SetWide(c:GetTall() - 12) icon:SetModel(mdl) icon:SetMouseInputEnabled(false)
		end
		local function iconButton(c, img, tip, fn)
			local b = c:Add("DButton")
			b:Dock(RIGHT) b:DockMargin(4, 0, 0, 0) b:SetWide(c:GetTall() - 12) b:SetText("") b:SetImage(img) b:SetTooltip(tip) b.DoClick = fn
		end
		local function lines(c, top, bottom) -- va al final: FILL toma lo que dejaron los demás
			local t = c:Add("DPanel")
			t:Dock(FILL) t:DockMargin(10, 0, 0, 0) t.top, t.bottom = top, bottom
			t.Paint = function(s, _, h)
				draw.SimpleText(s.top, "SkinShareBold", 0, h / 2 - 1, TEXT, TEXT_ALIGN_LEFT, TEXT_ALIGN_BOTTOM)
				draw.SimpleText(s.bottom, "SkinShare", 0, h / 2 + 1, TEXT_DIM, TEXT_ALIGN_LEFT, TEXT_ALIGN_TOP)
			end
			return t
		end
		local function check(text, value, onChange)
			local c = adm:Add("DCheckBoxLabel")
			c:Dock(TOP) c:DockMargin(10, 10, 8, 0) c:SetText(text) c:SetDark(true) c:SetValue(value)
			c.OnChange = function(_, v) onChange(v) end
		end

		build = function()
			for _, t in pairs(tabs) do t:Clear() end

			adm = tabs.players
			hint(T("aPlayersHint"))
			for _, p in ipairs(player.GetAll()) do
				local o = p:GetNWString("skinshare_mdl") ~= "" and { wsid = p:GetNWString("skinshare_wsid"), mdl = p:GetNWString("skinshare_mdl") }
				local banned, sid = p:GetNWBool("skinshare_banned"), p:IsBot() and p:Nick() or p:SteamID64()
				-- toda la tarjeta es clicable (izquierdo o derecho) y abre las acciones con texto
				local c = card(56)
				c:SetCursor("hand")
				c.Paint = function(self, w, h) draw.RoundedBox(6, 0, 0, w, h, self:IsHovered() and SURFACE_HI or SURFACE) end
				c.OnMousePressed = function()
					local opts = {}
					if o then opts[#opts + 1] = { T("aStrip"), "icon16/user_delete.png", function() run("strip", sid) end } end
					if o and o.wsid ~= "0" then
						opts[#opts + 1] = { T("aBlockSkin"), "icon16/shield.png", function() blockedMdl[o.wsid] = o.mdl run("blockaddon", o.wsid) end }
					end
					if #opts > 0 then opts[#opts + 1] = false end
					opts[#opts + 1] = banned and { T("aUnban"), "icon16/accept.png", function() run("unban", sid) end }
						or { T("aBan"), "icon16/cancel.png", function() run("ban", sid) end }
					menu(opts)
				end
				modelIcon(c, o and o.mdl or p:GetModel())
				-- también como botones a la vista (de derecha a izquierda: permiso, bloquear, quitar)
				iconButton(c, banned and "icon16/accept.png" or "icon16/cancel.png", T(banned and "aUnban" or "aBan"), function() run(banned and "unban" or "ban", sid) end)
				if o and o.wsid ~= "0" then
					iconButton(c, "icon16/shield.png", T("aBlockSkin"), function() blockedMdl[o.wsid] = o.mdl run("blockaddon", o.wsid) end)
				end
				if o then iconButton(c, "icon16/user_delete.png", T("aStrip"), function() run("strip", sid) end) end
				local t = lines(c, p:Nick(), (o and string.StripExtension(string.GetFileFromFilename(o.mdl)) or T("aNoSkin"))
					.. (banned and "   ·   " .. T("aBanned") or ""))
				t:SetMouseInputEnabled(false)
			end

			adm = tabs.blocked
			local ids = items(CV.addons)
			hint(#ids == 0 and T("aNoneBlocked") or T("aBlockedHint"))
			for _, wsid in ipairs(ids) do
				local c = card(56)
				if blockedMdl[wsid] then modelIcon(c, blockedMdl[wsid]) end
				iconButton(c, "icon16/arrow_undo.png", T("aUnblock"), function() run("set", "addons", without(CV.addons, wsid)) end)
				local t = lines(c, "Workshop " .. wsid, "steamcommunity.com/sharedfiles/filedetails/?id=" .. wsid)
				steamworks.FileInfo(wsid, function(info) if info and info.title and IsValid(t) then t.top = info.title end end)
			end

			adm = tabs.server
			local gm = engine.ActiveGamemode()
			check(T("aEnabled"), CV.enabled:GetBool(), function(v) set("enabled", v and 1 or 0) end)
			check(T("aThisMode"):format(gm), not listed(CV.gamemodes, gm), function(v)
				set("gamemodes", v and without(CV.gamemodes, gm) or with(CV.gamemodes, gm))
			end)
			check(T("aAdminOnly"), CV.adminonly:GetBool(), function(v) set("adminonly", v and 1 or 0) end)
			check(T("aHands"), CV.hands:GetBool(), function(v) set("hands", v and 1 or 0) end)
			check(T("aPriority"), CV.priority:GetBool(), function(v) set("priority", v and 1 or 0) end)
			hint(T("aPriorityHint"))
			for _, other in ipairs(items(CV.gamemodes)) do
				if other:lower() ~= gm:lower() then
					local c = card(36)
					iconButton(c, "icon16/arrow_undo.png", T("aUnblock"), function() run("set", "gamemodes", without(CV.gamemodes, other)) end)
					lines(c, T("aOffIn"):format(other), "")
				end
			end
			slider(adm, T("aCooldown"), 0, 60, 0, CV.cooldown:GetInt(), function(v) set("cooldown", v) end):DockMargin(10, 10, 8, 0)
			slider(adm, T("aMaxSize"), 10, 2048, 0, CV.maxsize:GetInt(), function(v) set("maxsize", v) end):DockMargin(10, 4, 8, 0)
		end
		build()
		local adminTab = sheet:AddSheet(T("admin"), sub, "icon16/shield.png").Tab
		-- al volver a la pestaña se ve la skin que cada quien trae ahora
		sheet.OnActiveTabChanged = function(_, _, new) if new == adminTab then build() end end
	end

	-- preview: arrastra para girar, rueda para zoom
	local preview = f:Add("DModelPanel")
	preview:Dock(FILL) preview:DockMargin(0, 0, 8, 0) preview:SetFOV(36) preview:SetAnimated(true)
	preview:SetCamPos(Vector(0, 0, 0)) preview:SetLookAt(Vector(-100, 0, -22))
	local yaw, zoom = 0, 0
	function preview:DragMousePress(code) if code == MOUSE_LEFT then self.px = gui.MouseX() end end
	function preview:DragMouseRelease() self.px = nil end
	function preview:OnMouseWheeled(d) zoom = math.Clamp(zoom + d * 8, -80, 60) end
	function preview:LayoutEntity(ent)
		self:RunAnimation()
		if self.px then yaw = yaw + gui.MouseX() - self.px self.px = gui.MouseX() end
		ent:SetAngles(Angle(0, yaw, 0))
		ent:SetPos(Vector(-100 + zoom, 0, -61))
	end

	local list = allModels()
	local sel = {}
	local hands -- { model, skin, body, name } de otro modelo; nil = las del modelo elegido
	local basePaint = preview.Paint
	function preview:Paint(w, h)
		draw.RoundedBox(8, 0, 0, w, h, BG_PREVIEW)
		basePaint(self, w, h)
		draw.SimpleText(T("hint"), "SkinShare", 10, 8, Color(255, 255, 255, 110))
		if hands and CV.hands:GetBool() then draw.SimpleText(T("handsFrom"):format(hands.name), "SkinShareBold", w - 10, 8, TEXT, TEXT_ALIGN_RIGHT) end
		if sel.mdl then
			draw.SimpleTextOutlined(list[sel.mdl] or string.StripExtension(string.GetFileFromFilename(sel.mdl)), "DermaLarge",
				w / 2, h - 12, color_white, TEXT_ALIGN_CENTER, TEXT_ALIGN_BOTTOM, 1, Color(0, 0, 0, 160))
		end
	end

	-- manos de otro modelo: se quedan puestas mientras pruebas skins
	local function handsOf(mdl)
		local h = CV.hands:GetBool() and handsFor(mdl, addonFor(mdl))
		if not h or h.model == "" then return end
		return { model = h.model:lower(), skin = tonumber(h.skin) or 0, body = tostring(h.body or "0000000"),
			name = list[mdl] or string.StripExtension(string.GetFileFromFilename(mdl)) }
	end

	local function pick(mdl, skin, bg, flex)
		mdl = mdl:lower()
		preview:SetModel(mdl)
		local ent = preview.Entity
		if not IsValid(ent) then sel = {} return end
		sel = { mdl = mdl, skin = skin or 0, bg = bg or {}, flex = flex or {} }
		ent.GetPlayerColor = function() return pcol:GetVector() end
		local seq = ent:LookupSequence("idle_all_01")
		if seq > 0 then ent:ResetSequence(seq) end

		bgPanel:Clear()
		ent:SetSkin(sel.skin)
		if ent:SkinCount() > 1 then
			slider(bgPanel, "Skin", 0, ent:SkinCount() - 1, 0, sel.skin, function(v) sel.skin = v ent:SetSkin(v) end)
		end
		for i = 0, ent:GetNumBodyGroups() - 1 do
			sel.bg[i] = sel.bg[i] or 0
			ent:SetBodygroup(i, sel.bg[i])
			if ent:GetBodygroupCount(i) > 1 then
				slider(bgPanel, ent:GetBodygroupName(i), 0, ent:GetBodygroupCount(i) - 1, 0, sel.bg[i], function(v) sel.bg[i] = v ent:SetBodygroup(i, v) end)
			end
		end

		flexPanel:Clear()
		for i = 0, ent:GetFlexNum() - 1 do
			sel.flex[i] = sel.flex[i] or 0
			ent:SetFlexWeight(i, sel.flex[i])
			local lo, hi = ent:GetFlexBounds(i)
			slider(flexPanel, ent:GetFlexName(i), lo, hi, 2, sel.flex[i], function(v) sel.flex[i] = v ent:SetFlexWeight(i, v) end)
		end

		bgTab:SetVisible(#bgPanel:GetCanvas():GetChildren() > 0)
		flexTab:SetVisible(ent:GetFlexNum() > 0)
		sheet.tabScroller:InvalidateLayout(true)
	end

	local function current()
		local ent = preview.Entity
		local bg, fl = {}, {}
		for i = 0, ent:GetNumBodyGroups() - 1 do bg[#bg + 1] = sel.bg[i] or 0 end
		for i = 0, ent:GetFlexNum() - 1 do fl[#fl + 1] = string.format("%.2f", sel.flex[i] or 0) end
		return { wsid = addonFor(sel.mdl), mdl = sel.mdl, skin = sel.skin, hands = hands,
			bg = table.concat(bg, " "), flex = table.concat(fl, " "), col = pcol:GetVector(), wcol = wcol:GetVector() }
	end

	local function load(c)
		pcol:SetVector(c.col) wcol:SetVector(c.wcol)
		hands = c.hands
		pick(c.mdl, c.skin, nums(c.bg), nums(c.flex))
	end

	-- no util.IsValidModel: en cliente rechaza todo lo que el server no precacheó (las skins de tus addons)
	local function showable(mdl)
		return file.Exists(mdl, "GAME") and not (mdl:find("_anm", 1, true) or mdl:find("_animations", 1, true)
			or mdl:find("_gestures", 1, true) or mdl:find("_postures", 1, true))
	end
	local addFav -- definida abajo, después de refreshFavs
	local function populate()
		grid:Clear()
		local q = search:GetValue():lower()
		local byCat = {}
		for mdl, name in pairs(list) do
			local cat = cats[mdl] or language.GetPhrase(OTHER)
			if (q == "" or name:lower():find(q, 1, true) or cat:lower():find(q, 1, true)) and showable(mdl) then
				byCat[cat] = byCat[cat] or {}
				byCat[cat][mdl] = name
			end
		end
		for cat, mdls in SortedPairs(byCat) do
			local label = grid:Add("DLabel")
			label.OwnLine = true
			label:SetFont("SkinShareBold") label:SetText(cat) label:SetTextColor(TEXT_DIM) label:SetTall(22) label:SizeToContentsX()
			for mdl, name in SortedPairsByValue(mdls) do
				local icon = grid:Add("SpawnIcon")
				icon:SetSize(72, 72) icon:SetModel(mdl) icon:SetTooltip(name)
				icon.DoClick = function() pick(mdl) end
				icon.DoRightClick = function()
					local opts = {
						{ T("select"), "icon16/user.png", function() pick(mdl) end },
						{ T("addFav"), "icon16/star.png", function() pick(mdl) addFav() end },
						false,
						{ T("copyPath"), "icon16/page_copy.png", function() SetClipboardText(mdl) end },
						{ T("rebuild"), "icon16/arrow_refresh.png", function() icon:RebuildSpawnIcon() end },
					}
					local h = handsOf(mdl)
					if h then table.insert(opts, 3, { T("useHands"), "icon16/connect.png", function() hands = h end }) end
					menu(opts)
				end
			end
		end
	end
	search.OnValueChange = populate
	populate()
	-- addons recién suscritos/activados sin reiniciar el mapa
	rescan.DoClick = function() list = allModels() populate() end

	local function refreshFavs()
		favGrid:Clear()
		for i, fav in ipairs(data.favs) do
			local icon = favGrid:Add("SpawnIcon")
			icon:SetSize(96, 96) icon:SetModel(fav.cfg.mdl, fav.cfg.skin or 0) icon:SetTooltip(fav.name)
			local over = icon.PaintOver
			icon.PaintOver = function(s, w, h)
				if over then over(s, w, h) end
				draw.SimpleTextOutlined(fav.name, "SkinShareBold", w / 2, h - 4, color_white, TEXT_ALIGN_CENTER, TEXT_ALIGN_BOTTOM, 1, color_black)
			end
			icon.DoClick = function() load(fav.cfg) end
			icon.DoRightClick = function()
				menu({
					{ T("load"), "icon16/user_go.png", function() load(fav.cfg) end },
					{ T("overwrite"), "icon16/disk.png", function()
						if sel.mdl then fav.cfg = current() saveData(data) refreshFavs() end
					end },
					{ T("rename"), "icon16/textfield_rename.png", function()
						Derma_StringRequest(T("rename"), T("namePrompt"), fav.name, function(name)
							if name ~= "" then fav.name = name saveData(data) refreshFavs() end
						end)
					end },
					false,
					{ T("delete"), "icon16/delete.png", function() table.remove(data.favs, i) saveData(data) refreshFavs() end },
				})
			end
		end
		noFavs:SetVisible(#data.favs == 0)
	end
	refreshFavs()
	-- guarda lo que está en el preview (modelo + skin + bodygroups + cara + colores)
	addFav = function()
		if not sel.mdl then return end
		local cfg = current()
		Derma_StringRequest(T("favorite"), T("namePrompt"), list[sel.mdl] or string.StripExtension(string.GetFileFromFilename(sel.mdl)), function(name)
			if name == "" then return end
			table.insert(data.favs, { name = name, cfg = cfg }) saveData(data) refreshFavs()
		end)
	end
	preview.DoRightClick = function()
		if not sel.mdl then return end
		local opts = {
			{ T("addFav"), "icon16/star.png", addFav },
			{ T("reset"), "icon16/arrow_refresh.png", function() hands = nil pick(sel.mdl) end },
		}
		if hands then opts[#opts + 1] = { T("ownHands"), "icon16/disconnect.png", function() hands = nil end } end
		menu(opts)
	end

	button(bar, T("remove"), LEFT, function()
		data.last = nil saveData(data)
		choose({ wsid = "none" })
		notification.AddLegacy(T("removed"), NOTIFY_GENERIC, 3)
	end)
	-- en la barra de título, junto a cerrar
	local bug = f:Add("DImageButton")
	bug:SetImage("icon16/bug.png") bug:SetSize(16, 16) bug:SetTooltip(T("report"))
	bug.DoClick = function()
		local text = report()
		SetClipboardText("[code]" .. text .. "[/code]")
		file.Write("skinshare_report.txt", text)
		notification.AddLegacy(T("reportDone"), NOTIFY_HINT, 8)
		chat.AddText(Color(90, 175, 255), "[SkinShare] ", color_white, T("reportDone"))
		gui.OpenURL(BUGS)
	end
	local layout = f.PerformLayout
	f.PerformLayout = function(s, w, h) layout(s, w, h) bug:SetPos(w - 31 - 4 - 24, 4) end
	button(bar, T("reset"), LEFT, function() if sel.mdl then hands = nil pick(sel.mdl) end end)
	local dice = button(bar, "", LEFT, function()
		local pool = {}
		for mdl in pairs(list) do if showable(mdl) then pool[#pool + 1] = mdl end end
		if #pool > 0 then pick(pool[math.random(#pool)]) end
	end)
	dice:SetWide(34) dice:SetImage("icon16/arrow_switch.png") dice:SetTooltip(T("random"))
	local applyBtn = button(bar, T("apply"), FILL, function()
		if not sel.mdl then return end
		data.last = current() saveData(data)
		-- la ventana se queda abierta para seguir probando (p. ej. frente a un espejo)
		if share(data.last) then
			notification.AddLegacy(T("applied"), NOTIFY_GENERIC, 3)
			surface.PlaySound("buttons/button14.wav")
		end
	end)
	applyBtn:SetFont("SkinShareBold") applyBtn:SetTextColor(color_white)
	applyBtn.Paint = function(s, w, h) draw.RoundedBox(4, 0, 0, w, h, s:IsHovered() and ACCENT_HI or ACCENT) end

	derma.RefreshSkins() -- los paneles creados sin padre cachearon el skin Default

	-- arranca con lo que traes puesto
	local bg, flex = {}, {}
	for i = 0, me:GetNumBodyGroups() - 1 do bg[i] = me:GetBodygroup(i) end
	for i = 0, me:GetFlexNum() - 1 do flex[i] = me:GetFlexWeight(i) end
	if data.last and data.last.mdl == me:GetModel():lower() then hands = data.last.hands end
	pick(me:GetModel(), me:GetSkin(), bg, flex)
end)

-- skinshare_fav "nombre": usa un favorito sin abrir el menú (sirve para binds)
concommand.Add("skinshare_fav", function(_, _, args)
	local data, name = loadData(), (args[1] or ""):lower()
	for _, fav in ipairs(data.favs) do
		if fav.name:lower() == name then data.last = fav.cfg saveData(data) share(fav.cfg) return end
	end
	print("[SkinShare] favorite not found: " .. name)
end, function(cmd)
	local out = {}
	for _, fav in ipairs(loadData().favs) do out[#out + 1] = cmd .. ' "' .. fav.name .. '"' end
	return out
end)

-- skinshare_random: un favorito al azar (para binds)
concommand.Add("skinshare_random", function()
	local data = loadData()
	local fav = table.Random(data.favs)
	if not fav then return warn(T("noFavsRandom")) end
	data.last = fav.cfg saveData(data) share(fav.cfg)
end)

-- ícono en el menú C de Sandbox
list.Set("DesktopWindows", "SkinShare", {
	title = "SkinShare", icon = "icon64/playermodel.png",
	init = function(_, window) window:Remove() RunConsoleCommand("skinshare") end,
})

