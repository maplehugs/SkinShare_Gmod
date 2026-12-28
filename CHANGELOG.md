# Changelog

## Sin publicar
- Fix: el ícono del bicho del menú abría Suggestions en vez de Bug reports.

## v0.15.2 — 2026-12-28
- Fix: tras un cambio de mapa o al reconectarse sin cerrar el juego, las skins que ya se habían bajado se rechazaban con "it would replace" y se veía el modelo default. Lo montado sigue montado aunque el Lua se reinicie; ahora se reconoce como el mismo addon.
- Fix: los demás podían ver una de tus skins y las otras no. Muchas skins traen los mismos archivos (p. ej. `materials/shared/normal.vtf`), y con que uno ya existiera la siguiente se rechazaba con "it would replace". Ahora un archivo idéntico no cuenta como reemplazo; uno distinto sí se sigue rechazando.
- Fix: si estabas suscrito a una skin que el juego todavía no terminaba de montar, SkinShare la daba por lista y no se veía.
- Fix: las manos elegidas salían un instante y volvían a las otras si un addon como Outfitter también pone manos. Las de SkinShare se ponen al final.
- Fix (server dedicado): al cambiar de skin rápido podía quedar la anterior, o volver sola después de quitártela, si terminaba de bajar más tarde que la nueva.
- Fix (server dedicado): si el gamemode te vuelve un prop, la skin ya no lo tapa.
- Fix (host con Enhanced PlayerModel Selector): quien no traía skin de SkinShare ni el "force" del selector (y los bots) se quedaba sin modelo, con un error "stack overflow". Los dos addons se llamaban uno al otro sin parar.

## v0.15.1 — 2026-12-26
- Fix: en un server dedicado los demás podían seguir viéndote con el modelo default. El aviso de tu skin apuntaba a la entidad del jugador, y a quien iba entrando o estaba lejos esa entidad todavía no le existía, así que el aviso se perdía. Ahora va por UserID y se te pone la skin en cuanto apareces.
- Fix: si otro addon corta el hook `PrePlayerDraw`, la skin de los demás se pone igual.

## v0.15.0 — 2026-12-26
- **Manos de otro modelo**: clic derecho a un modelo > "Use its hands", y "Use and share". Se quedan puestas mientras pruebas otros modelos (el preview dice de quién son) y se guardan en favoritos; se quitan con Reset o clic derecho en el preview. Solo sale en modelos que traen manos. Te las pone tu propio juego y solo las ves tú en primera persona. Viene apagada: Admin > Server > "Let players use another model's hands" (`sv_skinshare_hands 1`).
- El menú queda solo en inglés: se quitan el botón EN/ES y `skinshare_language`.
- Fix: en un server dedicado que no tiene el addon, la v0.14.1 rechazaba la skin. Un dedicado no puede descargar del Workshop, así que ahora la skin queda **solo visual**: el server sigue con el modelo del gamemode (hitboxes y animaciones normales) y el juego de cada jugador le pone el modelo, la skin y los bodygroups, también para ti mismo, y tú te pones tus manos. Aguanta morir y respawnear, y el cuerpo también sale con la skin. Sin flexes. Sale una línea en el reporte de errores, no en el chat.
- Server dedicado con el módulo [gmsv_workshop](https://github.com/WilliamVenner/gmsv_workshop) instalado: SkinShare lo carga y el server descarga y monta las skins como en p2p (completas). Sin probar con el módulo real.
- `sv_skinshare_visualonly 1` (no está en el menú): fuerza el modo solo visual en cualquier server, para probarlo siendo host.

## v0.14.1 — 2026-12-25
- Fix: las manos del viewmodel casi nunca salían al entrar a la partida de otro (el Lua de tus addons no corre ahí y se adivinaban por nombre de archivo). Ahora se leen los `AddValidHands` del Lua de tus addons montados, con su skin y bodygroups, y el server las pone igual que el gamemode base. Se buscan al compartir, así que los favoritos viejos también se arreglan. El adivinado por nombre queda de respaldo.
- Fix: los demás veían tu skin y tú seguías con el modelo del gamemode. Cada cliente se ponía el modelo por su cuenta antes de que el server lo aplicara; ahora nadie lo ve hasta que el server lo pone (el cliente solo refresca un modelo que quedó en ERROR mientras montaba).
- Fix: si un jugador no podía montar la skin (descarga fallida, muy pesada, pisa archivos), el server lo esperaba 60 s en cada cambio. Ahora ese cliente avisa que no pudo y no se le espera.
- Fix: un addon al que estás suscrito pero tienes desactivado (p. ej. por un preset de addons) se daba por montado. Ahora se monta.
- Server dedicado: si no puede descargar del Workshop y no tiene el addon, la skin se rechaza al momento con un aviso en el chat, en vez de quedar a medias 60 s.
- `skinshare_debug` compara las manos leídas del Lua contra las registradas (siendo host deben coincidir).

## v0.14.0 — 2026-10-11
- Fix: skins con las texturas en otro addon (un "Texture Pack" en Required items del Workshop) se veían sin texturas para los demás. Ahora también se descargan y montan los Required items, antes que el modelo (sin dependencias de dependencias, y cuentan para el tamaño máximo).
- Fix: skins cuya ruta tiene espacios (p. ej. `models/kuge/private military contractor/...`) el server las rechazaba en silencio. Ahora se aceptan, y si el server rechaza una skin te avisa en el chat.
- Fix: elegir una skin de un addon tuyo más pesado que el tamaño máximo tardaba 60 s en aplicarse. Los addons a los que estás suscrito ya están montados y no se revisan.
- Ya no hace falta el tag "Model" en el Workshop (p. ej. Bonnie de Fortnite no lo tiene). En su lugar, no se monta en los demás ningún addon que pisaría archivos que ya existen en el juego (packs que reemplazan texturas, sonidos o modelos).
- Una skin ya montada en esta sesión no se vuelve a descargar ni montar.
- Botón de errores (bicho, junto a cerrar): copia un reporte (versión, 32/64 bits, settings, skins de cada jugador y los últimos eventos) y abre la discusión de Bug reports para pegarlo. También se guarda en `data/skinshare_report.txt`.
- Letra más grande en todo el menú y texto del botón EN/ES visible en el fondo oscuro.

## v0.13.0 — 2026-10-10
- Prioridad sobre otros selectores de playermodel: si Enhanced PlayerModel Selector (u otro addon) fuerza los modelos, ahora gana la skin de SkinShare. Quien no tenga skin de SkinShare se queda con el modelo del otro addon. Casilla en Admin > Server (`sv_skinshare_priority`, activada por defecto).
- Modelos agrupados por categoría, como el selector nuevo de Sandbox: la categoría que registra el addon o, si no tiene, el nombre del addon. El buscador también busca por categoría.

## v0.12.1 — 2026-10-10
- Panel Admin rehecho, con subpestañas:
  - **Jugadores:** tarjetas con el ícono de la skin y 3 botones (quitar skin, bloquear esa skin para todos, no dejar que use skins). Clic en la tarjeta abre las mismas acciones con texto. La skin de cada jugador se lee del server (antes a veces no aparecía).
  - **Skins bloqueadas:** lista con el nombre del addon y botón Desbloquear.
  - **Server:** casillas (activado, activado en este modo de juego, solo admins) y sliders. Sin campos de texto.
- "Usar y compartir" y "Quitar skin" ya no cierran la ventana: sale un aviso y puedes seguir probando skins (en un espejo, por ejemplo).

## v0.12.0 — 2026-10-10
- Panel **Admin** en el menú (solo admins): activar/desactivar, solo admins, espera entre cambios, tamaño máximo del addon, modos de juego bloqueados (con botón para el modo actual), addons bloqueados y lista de jugadores para quitar la skin, bloquear su addon, banear/desbanear o copiar SteamID.
- Convars del server `sv_skinshare_*` (replicadas) y comando `skinshare_admin` para consola/RCON. El baneo se guarda con PData.
- Si un admin bloquea algo, las skins afectadas se quitan al momento. El cliente tampoco descarga addons bloqueados.
- Hook `SkinShareCanUse(ply)` para que otros addons o gamemodes bloqueen SkinShare.
- Botón de modelo aleatorio, `skinshare_random` (favorito al azar), copiar ruta del modelo y reescanear modelos sin cambiar de mapa.
- Avisos en el chat cuando el server no te deja usar SkinShare y por qué.

## v0.11.1 — 2026-10-10
- Fix: las manos no cambiaban (salían las default o se quedaban las de la skin anterior). Ahora el cliente siempre manda las manos de su skin, también las de modelos registrados por Lua, y el server las pone con el hook `PlayerSetHandsModel`, así sobreviven cuando el gamemode rearma las manos.

## v0.11.0 — 2026-10-10
- Fix: `!skin` ahora funciona en Murder estando vivo (Murder reenvía el chat de los vivos; ahora lo detecta el server antes que el gamemode). También `/skin`.
- Si los demás no pueden descargar tu skin (addon privado, sin tag Model o de más de 300 MB), te avisa en el chat en vez de fallar en silencio.
- Ícono de SkinShare en el menú C de Sandbox.
- `skinshare_fav "nombre"` para usar un favorito sin abrir el menú (se puede bindear).
- Favoritos: clic derecho → Sobrescribir con el actual. Modelos: clic derecho → Regenerar ícono.

## v0.10.0 — 2026-10-10
- Interfaz nueva con skin de Derma propio (plano oscuro, acento azul): botones, pestañas, sliders, buscador, scroll y menús combinan. El preview muestra el nombre del modelo y los controles.
- Ícono nuevo del Workshop.
- Clic derecho en un modelo: Seleccionar / Agregar a favoritos. Clic derecho en el preview: guardar en favoritos lo que tienes puesto (bodygroups, cara, colores).
- Favoritos ahora en cuadrícula con íconos: clic carga y clic derecho deja cargar, renombrar o borrar.
- El preview solo gira con clic izquierdo.

## v0.9.1 — 2026-10-09
- Fix: volvieron las skins que faltaban. `util.IsValidModel` en el cliente rechazaba los modelos que el server no había precacheado. Ahora se filtran solo los que no existen y los de animaciones.

## v0.9.0 — 2026-10-09
- Interfaz en inglés y español: sigue el idioma de GMod, con botón EN/ES y el convar `skinshare_language`.
- Se ocultan los modelos inválidos (ERROR, animaciones) de la cuadrícula.
- Ícono y descripción del Workshop.

## v0.8.0 — 2026-10-09
- Fix: las skins ya no se pierden si el Lua se recarga en caliente (la tabla del server ahora es global).
- Fix: TTT ya no pisa tu color al empezar cada ronda (hook `TTTPlayerSetColor`).
- Seguridad: solo se montan items del Workshop con tag Model y de hasta 300 MB.

## v0.7.1 — 2026-10-09
- Fix: Quitar skin ya no deja a los jugadores negros fuera de Sandbox (`cl_playercolor` solo existe ahí).
- Fix: el ack incluye el modelo, así que un ack de una skin anterior ya no libera la nueva antes de tiempo.
- Manos: primero `<modelo>_arms.mdl` y luego `c_arms*` del mismo addon; no se tocan si el modelo ya está registrado. Se reinician el skin y los bodygroups de las manos.
- El fallback de 60 s usa un contador propio.
- Vuelve el filtro `models > 0` (escanear todos los addons era lento).

## v0.7.0 — 2026-10-09
- La skin se aplica cuando todos los clientes la montaron (ack) o a los 60 s; evita que se queden con ERROR.
- `resource.AddWorkshop` para quien se una después.
- Manos: se mandan las `*_arms.mdl` de la carpeta del modelo (el Lua del cliente que las registra no corre en el server).
- Quitar skin restaura los colores del jugador.
- Ya no se descartan addons con `models = 0` (pasa cuando Steam no responde).
- Detección de `_anm` sin distinguir mayúsculas; las rutas se pasan a minúsculas.
- Límite de flexes subido a 8192; aviso en el chat si se manda muy rápido (cooldown 1 s).
- Favoritos guardados como lista (los nombres numéricos rompían el JSON). Los favoritos viejos se descartan.
- Fixes de UI: cuadrícula con scroll, preview inválido ya no truena.
- `skinshare_debug` en consola y versión en el título/consola.

## v0.6.1 — 2026-10-09
- Fix: los playermodels de los addons de los clientes se detectan por las animaciones de jugador que incluye el .mdl (`m_anm`/`f_anm`/`z_anm`), no por la ruta. Ahora aparecen skins como Mirage o Realistic Fish Head.

## v0.6.0 — 2026-10-09
- Pantalla de carga personalizada (`lua/autorun/server/loadingurl.lua`).

## v0.5.0 — 2026-10-09
- Preview: arrastrar para girar, rueda para zoom.
- Pestañas Favoritos, Cara (flexes) y Colores (jugador + arma).
- Las manos del viewmodel van con la skin.
- Recuerda tu última skin y te la pone al entrar.
- Botones Reiniciar y Quitar skin (vuelves a la del modo de juego).

## v0.4.1 — 2026-10-09
- Fix: error `SkinShareRawSetModel` nil (SetModel vive en la metatabla de Entity).
- Fix: los clientes ahora ven sus propias skins, buscando los .mdl en sus addons montados.

## v0.4.0 — 2026-10-09
- Fuerza la skin elegida por encima de la del gamemode (TTT, etc.). Solo reemplaza playermodels, así que Prop Hunt sigue funcionando.

## v0.3.0 — 2026-10-09
- Pestañas Bodygroups/Skin y Color. El server los aplica y se mantienen al respawnear.

## v0.2.0 — 2026-10-09
- Selector con preview 3D, cuadrícula de iconos y buscador (al estilo Enhanced PlayerModel Selector).
- El addon de origen se detecta solo. Los modelos del juego base se comparten sin descargar nada.

## v0.1.0 — 2026-10-09
- Primera versión: menú `!skin`, descarga y montaje en partida, se reaplica al respawnear y reenvía las skins a quien entra tarde.
