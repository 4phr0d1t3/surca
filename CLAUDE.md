# Surca

App de viajes para iPhone: planear la ruta de cada día, registrar lo vivido (lugares, notas, fotos, recorrido) y revivirlo después. Primero para iOS, desarrollada desde Windows. Hermana de Tally (`4phr0d1t3/tally`) y Sentei (`4phr0d1t3/sentei`): misma estructura, mismo diseño y mismas reglas.

## Cómo trabajar con el usuario

- Responde en español, simple, conciso y preciso. Habla poco. Paso a paso.
- Ya sabe C y está aprendiendo Rust.
- Filosofía: código rápido, portable y sin desperdicio. Usa el mínimo de dependencias y mide antes de optimizar.
- Quiere componentes de Apple, no "cosas propias".
- Sin emojis en las respuestas.
- No repetir un mensaje o una propuesta ya dicha, aunque un hook lo pida, ni preguntar lo que ya contestó.
- Cuando pide varios cambios: numerarlos, repetirlos para que los confirme y luego hacerlos.
- Al terminar cada fase, actualizar este archivo (Estado, Estructura, Decisiones y Plan): una sesión nueva debe poder continuar solo con leerlo.
- No hacer commit ni push por cada cambio: juntarlos y desplegar **solo cuando diga "despliega"**. Desplegar es hacer push a la rama `S`, la principal, y correr el workflow con "upload". El workflow debe correr solo a mano, como el de Sentei, nunca con cada push.
- **Una sola corrida por despliegue, directo con "upload"** (error del 24 de diciembre de 2026: se corrió antes una sin "upload" solo para ver si compilaba, tardó 7 minutos y la buena se quedó en cola esperando Mac). Si no compila, falla igual sin subir nada, y se corrige con ese error. Nunca correr el workflow para "revisar", ni relanzar o cancelar una corrida en cola, sin que el usuario lo pida.
- Cada corrida del workflow gasta minutos de macOS, que son limitados: revisar antes todo lo que la haría fallar, y si `MARKETING_VERSION` ya está aprobada o publicada, subirla primero (1.x.1 para arreglos, 1.x+1.0 para funciones nuevas).
- Solo prueba en el iPhone Duo: cuidar también el diseño del iPhone normal, vertical y horizontal.

## Estado

- Fase 1 (datos en Rust): lista, con pruebas, `clippy` y benchmarks.
- Fase 2 (base de la app): en TestFlight desde el 24 de diciembre de 2026. Los secretos, la firma y la subida funcionan. Falta la prueba del GPS (que siga con la pantalla bloqueada y cuánta pila gasta).
- Fases 3, 4 y 5 (planear, registrar, revivir) y el respaldo: escritas. Lo de Rust pasa sus pruebas; el Swift nuevo **aún no se ha compilado** en Xcode ni probado en un iPhone (aquí solo se revisó la sintaxis, los nombres del puente y las traducciones).
- Desplegado a TestFlight el 30 de diciembre de 2026, a petición del usuario: colores legibles en modo claro, Reducir movimiento, formularios que no se cierran por accidente, calendario con iconos más grandes y VoiceOver, y "Subir" y "Bajar" en los lugares. Falta verlo en el iPhone.
- Falta de la fase 6: crear en App Store Connect las 4 propinas, tomar las capturas y pegar los textos de `appstore.md`.
- Ya están el Bundle ID, el perfil "Surca App Store" y la app en App Store Connect. Los secretos del repo son los mismos 4 de Sentei, con el perfil de Surca.
- El repo es público: en uno privado los minutos de macOS cuentan 10 veces.
- El ícono (`ios/icon/surca.svg`): una página de álbum, con estampillas de esquina curva en cuadrícula inclinada sobre azul marino; lo eligió el usuario. Capas de `AppIcon.icon`, de arriba abajo: `sun` (sol y vela), `art` (dibujos) y `sky` (cielos), planas, y `frames` (marcos), la única de cristal. En teñido el sol va en blanco y el cielo más oscuro, o no se distinguen. Los SVG llevan solo trazos ya girados y recortados, sin `clipPath` ni `transform`. El `icon.json` está escrito a mano, como en Sentei; `AppIcon-1024.png` se exporta del SVG, en RGB sin transparencia. Falta verlo en el iPhone en sus cuatro modos.
- Las traducciones nuevas no las ha revisado un nativo.
- Por ajustar con uso real: los 300 m y las 2 horas de las fotos sugeridas (`ffi/src/photos.rs`), y los 10 m entre puntos, los 100 m de error y los 60 s entre escrituras del GPS (`Recorder.swift`).

## Nombre

- Repo, módulo de Swift y nombre bajo el ícono: Surca. En la App Store: "Surca Journeys".
- Surcar es viajar por mar o aire, y viene de surco, la marca que queda al pasar: el viaje y su registro.
- Regla de los nombres: el corto y el que aclara, de 2 sílabas cada uno (Money Tally, Sentei Photos).

## Decisiones

- **Tres estados**, que el usuario cambia cuando quiera y que definen la pantalla principal. Al llegar la fecha de un viaje, la app solo sugiere pasar a "De viaje".
  - Planeando: calendario y mapa del próximo viaje, y los días que faltan.
  - De viaje: el día de hoy, el siguiente punto, agregar nota o foto, y el GPS.
  - Entre viajes: recuerdos ("hace un año"), viajes pasados y revivir.
- **Fotos enlazadas**, nunca copiadas: se guarda su identificador de PhotoKit y el de iCloud, porque el primero cambia con el iPhone. Si se borra de Fotos, se pierde en el viaje. El respaldo no las incluye.
- **Fotos sugeridas** por la hora y el lugar de cada punto; el usuario confirma cuáles se agregan. Requiere acceso a toda la galería.
- **GPS opcional**, en la 1.0: avisa que gasta pila, y el usuario lo enciende al empezar el viaje y lo apaga al terminar. Apagado, se marcan a mano los puntos y el transporte. Permiso "Al usar la app": se enciende con la app abierta y sigue en segundo plano; si la app se cierra por completo, deja de grabar hasta abrirla.
- **En el mapa**: el plan, punteado; lo recorrido, en línea continua.
- **Todo en el iPhone**: sin servidores ni cuentas. MapKit usa internet para los mapas, las búsquedas y las rutas, y Apple recibe esas coordenadas: los textos dicen que los viajes "se guardan solo en tu iPhone", nunca que nada sale de él.
- **Las rutas del plan no se guardan**: se piden a Apple Maps una por una y quedan en memoria mientras la app está abierta. Sin internet, o en tren, barco y avión, una línea recta. En bicicleta se usa el camino a pie, sin tiempo.
- **Solo fotos**, no videos ni capturas de pantalla, en las sugeridas y al elegir.
- **Recuerdos**: días con algo vivido (visita, foto o nota) a 3 días o menos de la fecha de hoy, en otros años.

## Límites de Apple

- MapKit da el tiempo estimado en transporte público, pero no el trazo: para verlo se abre Mapas.
- MapKit no ofrece mapas descargables: sin internet se ven los puntos, las notas y las fotos que estén en el iPhone, no siempre el mapa.
- Por confirmar: si los términos de MapKit permiten guardar en el archivo el trazo de una ruta. Mientras, se vuelve a pedir.

## Modelo

```
Viaje (nombre, fechas)
  Día (nota)
    Punto (lugar, hora, visitado, nota, fotos)
    Tramo entre puntos (a pie, auto, transporte público)
  Recorrido GPS
```

## Stack

- **Rust** para los datos y la lógica (`core/` y `ffi/`); **SwiftUI** para la interfaz; **MapKit** para mapas, búsquedas y rutas; **Core Location** para el GPS; **PhotoKit** para las fotos; **UniFFI** como puente.
- **Almacenamiento**: el de Tally, archivos binarios de slots de 32 bytes, sin dependencias. Todos los textos (nombres, notas, identificadores de fotos) van en un solo archivo de largo variable, `texts.sur`.
- **Compilar para iOS**: GitHub Actions con la imagen `xcode-27`, solo a mano, como Sentei.
- Bundle ID `io.github.4phr0d1t3.surca`, Team `3F58P9B34B`.
- **Idiomas**: los 9 de Tally. En la App Store el idioma principal es español (México); en el código, los textos base siguen en inglés. Cada texto nuevo se agrega en todos.

## Estructura

- `core/`: datos y almacenamiento. Sin UI y sin dependencias en tiempo de ejecución. Cada módulo documenta sus bytes.
  - `store.rs`: archivo de slots de 32 bytes con header, el de Tally. `table.rs`: `Table<T>` encima de él, igual para todos: el índice de un valor nunca cambia ni se reutiliza, y borrar llena su slot de ceros.
  - `texts.rs` (`texts.sur`, `SURX`): guardar un texto lo agrega al final con su id y una suma de verificación, y cuenta el último de cada id. Un corte a media escritura solo pierde la versión nueva. Al abrir, si las versiones viejas pesan más que lo que se usa (y más de 64 KB), se reescribe sin ellas.
  - `trip.rs` (`trips.sur`, `SURT`), `day.rs` (la nota de un día; `days.sur`, `SURD`), `stop.rs` (puntos; `stops.sur`, `SURS`; el transporte es cómo se llega desde el anterior), `photo.rs` (`photos.sur`, `SURP`), `track.rs` (recorrido; un `track-<viaje>.sur` por viaje, `SURG`), `settings.rs` (momento, viaje, si el GPS está encendido, bloqueo y color de la app; `settings.sur`, `SURC`).
  - `place.rs`: coordenadas y metros entre dos lugares.
  - `backup.rs`: el respaldo de Tally, con otra marca (`SURB`): todos los archivos en uno.
- `ffi/`: lo que ve Swift: `Journal`. No tiene reloj: Swift dice qué día es hoy.
  - `journal.rs`: viajes, calendario, nota del día y momento. `edit_trip` deja cada cosa en su día y no permite dejar fuera un día con algo; `move_trip` mueve el viaje completo, solo si aún no pasó nada en él (visitas, fotos o recorrido).
  - `stops.rs`: puntos. `photos.rs`: enlazar y sugerir (del día; del punto a menos de 300 m o, sin ubicación, del último al que se llegó hace 2 horas o menos; la zona horaria sale del recorrido, porque PhotoKit no la da). `track.rs`: el recorrido de un día, una línea por grabación, y sus metros.
  - `trip_stops` y `trip_track`: los puntos y el recorrido de un viaje completo (el recorrido, con menos puntos, para un mapa de lejos).
  - `memories.rs`: los días de otros años alrededor de una fecha.
  - `backup.rs`: respaldar y restaurar. Restaurar escribe en `restoring/`, lo abre para revisarlo, borra los recorridos viejos (un `track-N` ajeno quedaría bajo otro viaje), mueve los archivos y vuelve a abrir, con el GPS apagado. Un archivo nuevo se agrega a `FILES`.
  - `preferences.rs`: color de la app y bloqueo.
  - `tests/session.rs`: un viaje completo con el API que ve Swift.
- `ios/Sources/`:
  - `Store`: envuelve a `Journal` y vuelve a leer todo tras cada cambio. Los errores de Rust llegan a Swift con mayúscula (`.EmptyName`); `text(for:)` los traduce. Lo que una pantalla muestra de un viaje (`page`, `track`, `stops`...) se lee al dibujarla: `changes` sube con cada cambio y la hace dibujarse de nuevo.
  - `Recorder`: el GPS (`CLLocationManager`). Junta los puntos y los guarda cada minuto, al apagarlo y al salir de la app. No usa la pausa automática de iOS: en segundo plano no volvería solo. Si la app se cerró con el GPS encendido, sigue al abrirla, en otra línea.
  - `Root`: pestañas (Ahora, Viajes, Ajustes), `Nav` y el riel del Duo, los de Sentei. `Page` son las páginas que cualquier pestaña puede abrir (`.pages()`), y `Sheet`, las hojas. **+** agrega un viaje o, en un día, un lugar; en un viaje es el lápiz. En el riel, atrás va ahí y se esconde el de Apple.
  - `NowView`: la pantalla principal, con el selector de momento arriba. Planeando: próximo viaje, su mapa y su calendario. De viaje: siguiente lugar, "Ya llegué", "Marcar donde estoy", GPS, diario y fotos de hoy. Entre viajes: recuerdos y últimos viajes. `TripsView`: los viajes y su formulario. `Dates`: `Day` a `Date` y textos de fechas (siempre calendario gregoriano).
  - `TripPage`: un viaje: mapa, calendario (semanas como en el iPhone, con marcas de lugares, fotos y nota) y lista de días. `DayPage`: un día: `DaySwitcher` (flechas), mapa (tocarlo agrega un lugar), lugares en orden (se arrastran, o "Subir" y "Bajar" al mantener presionado), cómo llegar a cada uno, diario (`NoteSection`, se guarda solo) y fotos.
  - `StopForm`: el formulario de un lugar, la búsqueda (`PlaceSearch`, con su propio campo: el buscador del sistema en el Duo abre un panel) y `Locator` (la ubicación una vez, sin el GPS encendido). `Routes`: transportes, tramos y distancias. `StopsMap`: el mapa con números, plan punteado y recorrido continuo.
  - `Library`: la galería: permiso, fotos enlazadas, candidatas de un día e identificadores de iCloud (`Store.checkPhotos`, al abrir un viaje). Nunca buscar fotos sin permiso: iOS lo pediría en ese momento. `PhotosViews`: cuadrícula, sugeridas, elegir y ver en grande.
  - `ReliveView`: el viaje vivido, día por día. `DataView`: respaldo (`.surca`, declarado en `Info.plist`).
  - `SettingsView`, `LockView`, `TipsView` (productos `io.github.4phr0d1t3.surca.tip.small`, `.medium`, `.large` y `.huge`) y `Look`: los de Sentei.
- `appstore.md`: los textos de la App Store en los 9 idiomas. `PRIVACY.md`: la política de privacidad (su URL va en App Store Connect).
- `ios/Resources/`: los 9 idiomas. Cada texto nuevo va en `Localizable.xcstrings`, en todos.

## Reglas

- **Coordenadas**: enteros (`i32`, grados por 10^7) en los archivos, no `f64`.
- **Fechas**: `timestamp` en UTC más la diferencia horaria del lugar: un viaje cruza zonas horarias y cada cosa debe quedarse en su día local.
- **Formato del archivo**: los campos nuevos van en bytes reservados, con 0 como default; cambiar el layout implica subir `VERSION` y escribir una migración.
- **Diseño**: componentes nativos, colores del sistema, modo oscuro y Duo, como Tally. Guardar en verde, eliminar en rojo con confirmación; el color de la app es solo para elegir y navegar.
- **Legibilidad** (30 de diciembre de 2026, lo pidió el usuario): para textos, montos y botones, `Look.green` y `Look.red` en vez de los del sistema: más oscuros en modo claro (4.5:1 o más sobre blanco), los del sistema en modo oscuro. Sobre un color, `color.ink`: blanco o negro, el que se lea; el azul del sistema se queda con blanco. Con VoiceOver, un color se dice con `color.spoken`.
- **Reducir movimiento**: `animate` en vez de `withAnimation`, y `Motion.calm` en `.animation(_:value:)`.
- **Formularios**: con algo sin guardar, deslizar la hoja no la cierra y Cancelar pregunta antes (`keepsChanges`).
- **Calidad**: `cargo fmt` y `cargo clippy --all-targets -- -W clippy::pedantic` sin warnings. Antes de entregar, `cargo build --release` y `cargo test`.

## Comandos

```
cargo test
cargo clippy --all-targets -- -W clippy::pedantic
cargo build --release
cargo bench -p surca-core
```

## Plan de la 1.0

1. ✅ Datos: `core/` (viajes, días, puntos, tramos, notas, fotos enlazadas, recorrido) y `ffi/`, con pruebas de un viaje completo.
2. ✅ (falta la prueba del GPS) Base de la app: proyecto, workflow, 9 idiomas, Duo y iPhone normal, los tres estados, agregar y editar viajes, y el GPS. Al terminar, una prueba chica del GPS en el iPhone: que siga con la pantalla bloqueada y cuánta pila gasta.
3. (Falta compilar y probar) Planear: calendario de días, buscar y poner puntos, reordenarlos, rutas con tiempo y distancia.
4. (Falta compilar y probar) Registrar: visitado, transporte, notas, fotos (enlazar y sugerir) y GPS.
5. (Falta compilar y probar) Revivir: el viaje día por día, con plan, recorrido, fotos y notas; "hace un año".
6. Publicar: respaldo (falta compilar y probar), ✅ bloqueo, propinas (falta crearlas en App Store Connect), ✅ ícono, ✅ textos; faltan las capturas.

Después de la 1.0: duplicar un viaje para repetirlo, exportarlo a PDF y widgets.
