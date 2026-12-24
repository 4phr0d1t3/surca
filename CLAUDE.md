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
- No hacer commit ni push por cada cambio: juntarlos y desplegar solo cuando diga "despliega". Desplegar es hacer push a la rama `S`, la principal, y correr el workflow con "upload".
- Cada corrida del workflow gasta minutos de macOS, que son limitados: revisar antes todo lo que la haría fallar, y si `MARKETING_VERSION` ya está aprobada o publicada, subirla primero (1.x.1 para arreglos, 1.x+1.0 para funciones nuevas).
- Solo prueba en el iPhone Duo: cuidar también el diseño del iPhone normal, vertical y horizontal.

## Estado

- Solo el plan: todavía no hay código.
- Falta registrar el Bundle ID y reservar el nombre en App Store Connect.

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
- **Todo en el iPhone**: sin servidores ni cuentas. MapKit usa internet para los mapas, las búsquedas y las rutas.

## Límites de Apple

- MapKit da el tiempo estimado en transporte público, pero no el trazo: para verlo se abre Mapas.
- MapKit no ofrece mapas descargables: sin internet se ven los puntos, las notas y las fotos que estén en el iPhone, no siempre el mapa.
- Por confirmar: si los términos de MapKit permiten guardar en el archivo el trazo de una ruta. Si no, se vuelve a pedir.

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
- **Almacenamiento**: el de Tally, archivos binarios de slots de 32 bytes, sin dependencias. Las notas y los identificadores de iCloud son texto de largo variable y van aparte (formato por definir en la fase 1).
- **Compilar para iOS**: GitHub Actions con la imagen `xcode-27`, solo a mano, como Sentei.
- Bundle ID `io.github.4phr0d1t3.surca`, Team `3F58P9B34B`.
- **Idiomas**: los 9 de Tally. Cada texto nuevo se agrega en todos.

## Reglas

- **Coordenadas**: enteros (`i32`, grados por 10^7) en los archivos, no `f64`.
- **Fechas**: `timestamp` en UTC más la diferencia horaria del lugar: un viaje cruza zonas horarias y cada cosa debe quedarse en su día local.
- **Formato del archivo**: los campos nuevos van en bytes reservados, con 0 como default; cambiar el layout implica subir `VERSION` y escribir una migración.
- **Diseño**: componentes nativos, colores del sistema, modo oscuro y Duo, como Tally. Guardar en verde, eliminar en rojo con confirmación; el color de la app es solo para elegir y navegar.
- **Calidad**: `cargo fmt` y `cargo clippy --all-targets -- -W clippy::pedantic` sin warnings. Antes de entregar, `cargo build --release` y `cargo test`.

## Plan de la 1.0

1. Datos: `core/` (viajes, días, puntos, tramos, notas, fotos enlazadas, recorrido) y `ffi/`, con pruebas de un viaje completo.
2. Base de la app: proyecto, workflow, 9 idiomas, Duo y iPhone normal, y los tres estados. Al terminar, una prueba chica del GPS en el iPhone: que siga con la pantalla bloqueada y cuánta pila gasta.
3. Planear: crear viaje, calendario de días, buscar y poner puntos, reordenarlos, rutas con tiempo y distancia.
4. Registrar: visitado, transporte, notas, fotos (enlazar y sugerir) y GPS.
5. Revivir: el viaje día por día, con plan, recorrido, fotos y notas; "hace un año".
6. Publicar: respaldo, bloqueo, propinas, ícono, textos y capturas.

Después de la 1.0: duplicar un viaje para repetirlo, exportarlo a PDF y widgets.
