# Foxium · Desarrollo en paralelo

**Objetivo de la primera entrega**. Abrir una pieza existente, asignar materiales, explorar un montaje explosionado, editar un boceto restringido y generar el desarrollo de una chapa con dos pliegues. Cada función debe poder probarse por separado.

Foxium es un CAD local para macOS en Apple Silicon. SwiftUI y MetalKit presentan el modelo. Open CASCADE calcula la geometría en C++20 mediante una API C. Consulta el [estado de las fases y la instalación](README.md) antes de comenzar.

## 1. Encargo para el coordinador

Copia este bloque en una sesión que pueda coordinar agentes. Para sesiones independientes usa el bloque de la sección 2.

> Actúa como integrador de Foxium. Lee README-AGENTES.md y README.md. Comprueba el estado de Git y ejecuta las pruebas de referencia. Si existe una base común, prepara una carpeta de trabajo independiente por agente. Delega A, B y C en paralelo. Reserva D para cuando A esté integrado porque comparten Engineering.swift y Model.swift. Si hay menos agentes disponibles, sigue la cola de la sección 3. Comunica a cada agente la carpeta, la rama, el identificador de la base y su ficha. Recoge y revisa los resultados, integra una entrega por vez y ejecuta las pruebas de la sección 5. Informa de lo aprobado, lo pendiente y los fallos reproducibles. No publiques ni sobrescribas cambios ajenos.

### Preparar la base una sola vez

Desde la raíz de Foxium, el integrador comprueba la rama, el estado y el identificador de partida.

```sh
git branch --show-current
git status --short --untracked-files=all
git rev-parse --verify HEAD
```

Si no existe `HEAD`, las ramas todavía no tienen una base. Para un repositorio nuevo, revisa los archivos que se incluirán antes de crear el primer commit local. Estos comandos son para el integrador con autorización para registrar la base.

```sh
git add -- .gitignore README.md README-AGENTES.md app engine examples mcp scripts tests
git diff --cached --stat
git diff --cached --check
```

Comprueba que el índice solo contiene el proyecto previsto, sin credenciales, rutas privadas ni binarios generados. Entonces crea la base local.

```sh
git commit -m "Base de Foxium para desarrollo paralelo"
```

Si ya existe historial, usa un commit que incluya el trabajo que deben recibir los agentes. Los cambios locales sin registrar no pasan a un worktree nuevo. Ejecuta las pruebas de referencia antes de repartir tareas. Si una falla, conserva el comando y el error original para distinguir regresiones.

```sh
base=$(git rev-parse --verify HEAD)
git worktree add -b fase/materiales ../Foxium-A "$base"
git worktree add -b fase/explosion ../Foxium-B "$base"
git worktree add -b fase/restricciones ../Foxium-C "$base"
git worktree list
```

Abre cada carpeta como espacio de trabajo independiente con permiso de escritura. Cada una tendrá su propio `build/`. Si los agentes solo pueden escribir en una carpeta común, usa turnos para las ediciones compartidas y las compilaciones. El script reconstruye la app y el ZIP en rutas fijas.

## 2. Encargo para cada agente

Sustituye los campos entre corchetes. Usa una sesión por ficha.

> Trabaja en Foxium como agente [ID] dentro de [carpeta], rama [rama], base [commit]. Lee README-AGENTES.md, tu ficha y las instrucciones del repositorio. Usa Ponytail en modo completo. Implementa la primera entrega de tu ficha con interfaz en español, validación, pruebas positivas y negativas y compatibilidad con documentos anteriores. Respeta la propiedad de archivos de la sección 4. Ejecuta las comprobaciones aplicables y entrega el informe de la sección 6. Si necesitas un archivo compartido, indica el símbolo y el cambio preciso al integrador. No cambies de rama, publiques, borres trabajo ajeno ni marques como probado algo que no ejecutaste.

## 3. Reparto y dependencias

| Agente | Fase | Primera entrega | Puede comenzar |
|---|---|---|---|
| A | 25 y 22 | Materiales por pieza, masa y CSV | Desde la base |
| B | 22 | Vista explosionada reversible | Desde la base |
| C | 21 | Diagnóstico de restricciones y grados de libertad | Desde la base |
| D | 23 | Dos pliegues y desarrollo DXF | Tras integrar A |
| E | 25 | Primer cálculo por elementos finitos en barras | Tras integrar A y acordar las unidades |
| F | 24 | Superficie NURBS de referencia | Tras acordar la API de superficies |
| G | 26 | Trayectoria CAM 2.5D simulada | Tras integrar D para usar su contorno plano |

**Con tres agentes de desarrollo**, asigna A, B y C. Después reparte D, E y F. G puede empezar en cuanto pase D. Con dos agentes, empieza con A y C, continúa con D y B y deja E, F y G para la siguiente ronda. Los números de fase identifican áreas y no implican que las anteriores estén cerradas.

**Estado al 23 de diciembre de 2026**. Las primeras entregas de A a G están integradas en `main` y pasan la integración completa. Falta la prueba manual de la sección 5. Las fichas siguientes se conservan como referencia de lo acordado. El trabajo pendiente de cada fase está en el [README](README.md#estado-del-desarrollo).

### A · Materiales físicos

- **Archivos**. `app/Engineering.swift` y las secciones de `Feature`, `Body` y `Kernel.bodies` en `app/Model.swift`. El integrador conecta el inspector de `app/Foxium.swift`.
- **Entrega**. Material editable por pieza con nombre, densidad en g/cm³ y módulo de Young opcional en GPa. Separa material físico y acabado visual. Guarda la asignación, conserva la herencia al transformar o duplicar y permite deshacer. Los documentos sin material deben seguir abriendo con la opción de densidad uniforme identificada como estimación.
- **Aceptación**. Dos cubos de 10 mm de lado con centros X en 5 y 25 mm y densidades 2 y 8 dan 2 g y 8 g, masa total 10 g y centro de masa X en 21 mm. El CSV debe coincidir con la interfaz. Rechaza densidad cero, negativa o no finita. Comprueba guardar, reabrir y cambiar un material sin alterar el otro.

### B · Vista explosionada

- **Archivos**. `app/Simulation.swift`, `app/Viewport.swift` y, si hace falta, `app/Explosion.swift` nuevo.
- **Entrega**. Añade un control de separación con restablecimiento en una vista de montaje. Usa desplazamientos de presentación por identificador estable. Define una dirección determinista para cuerpos concéntricos. El integrador habilita la entrada desde Vista incluso sin articulaciones.
- **Aceptación**. Prueba tres cuerpos, incluidos dos concéntricos. A separación cero deben coincidir exactamente con su posición original. Con separación activa deben moverse caras y aristas juntas. Al cerrar, volumen, historial, selección, interferencias y coordenadas exportadas siguen iguales. Verifica también la simulación de engranajes existente.

### C · Restricciones de boceto

- **Archivos**. `app/PolygonSketch.swift`, `app/PolygonEditor.swift` y, si resulta necesario, `app/ConstraintSolver.swift` nuevo.
- **Entrega**. Calcula grados de libertad locales en perfiles rectos con puntos fijos, horizontalidad, verticalidad y distancias. Distingue restricciones dependientes de incompatibles. Identifica los segmentos implicados y conserva el último estado válido si falla la resolución. Indica cuándo una relación queda fuera del cálculo.
- **Aceptación**. Una línea abierta libre tiene cuatro grados de libertad. Fijar un extremo deja dos, imponer horizontalidad deja uno y fijar una longitud positiva deja cero. Una regla redundante no debe volver negativo el recuento. Prueba un ciclo incompatible y verifica que los arcos, tangencias y perfiles antiguos siguen funcionando.

### D · Chapa con varios pliegues

- **Archivos**. `SheetBend` en `app/Engineering.swift`, la operación de chapa en `app/Model.swift` y un editor dedicado si hace falta. Coordina el inspector y los parámetros MCP con integración.
- **Entrega**. Permite definir tres tramos rectos y dos giros con sentido, radio interior y factor K. Conserva las piezas anteriores de un pliegue. Calcula el perfil y el desarrollo a partir de los mismos datos. Exporta el perímetro de corte separado de cualquier marca de pliegue.
- **Aceptación**. Para tramos de 40, 20 y 30 mm, dos giros de 90°, radio interior de 3 mm, espesor de 2 mm y K de 0,4, el desarrollo mide `90 + 3,8π ≈ 101,9381 mm`. Prueba perfiles U y Z, rechazo de autointersecciones y DXF cerrado en mm. Comprueba que un archivo sin ángulo sigue usando 90°.

### E · Análisis estructural

- **Archivos**. `app/BarAnalysis.swift` y `app/BarAnalysisView.swift` nuevos. Consume los materiales de A.
- **Entrega**. Comienza con elementos de barra axiales 1D, apoyos, cargas nodales, desplazamientos y reacciones. Muestra unidades, hipótesis y errores de sistemas singulares. Mantén el cálculo analítico independiente como referencia.
- **Aceptación**. Para L = 100 mm, A = 100 mm², E = 200 GPa y F = 1000 N, espera 10 MPa, desplazamiento de 0,005 mm y reacción de −1000 N. Compara uno y diez elementos. Rechaza un sistema sin apoyo y un módulo ausente. Identifica explícitamente el alcance 1D en la interfaz y los informes.

### F · Superficies NURBS

- **Archivos**. `engine/src/surfaces.cpp` y `app/SurfacePreview.swift` nuevos. El integrador registra fuentes y firmas de la API C.
- **Entrega**. Crea una superficie rectangular a partir de una malla de puntos de control y muéstrala en una vista previa. Acuerda cómo gestionar y liberar una superficie abierta antes de conectarla al visor. Conserva la validación de sólidos de `engine/src/engine.cpp`.
- **Aceptación**. Una red coplanaria debe producir una superficie plana. Elevar un punto interior debe modificar la superficie. Rechaza redes incompletas y valores no finitos. Una superficie abierta no debe aparecer como sólido imprimible ni aportar masa.

### G · CAM 2.5D

- **Archivos**. `app/Toolpath.swift` y `app/ToolpathPreview.swift` nuevos. Usa el contorno numérico de D antes de serializarlo a DXF.
- **Entrega**. Simula un recorrido exterior de un contorno cerrado con diámetro de herramienta, profundidad, avance y altura de retirada. Diferencia desplazamientos en vacío y corte. La primera entrega se limita a simulación local.
- **Aceptación**. En un rectángulo de 60 × 40 mm y una fresa de Ø6 mm, el recorrido exterior del centro de herramienta tiene una envolvente de 66 × 46 mm. Rechaza contornos abiertos, diámetros inválidos y alturas de retirada incompatibles. Quedan pendientes el posprocesador específico de máquina y la validación física.

## 4. Archivos compartidos y contratos

| Área | Regla de integración |
|---|---|
| `app/Foxium.swift`, `app/Automation.swift` | El integrador conecta menús, inspector, comandos e historial. Cada agente entrega la firma de su vista y un ejemplo de llamada. |
| `app/Model.swift`, `app/Engineering.swift` | A primero, D después. Los demás agentes leen estos archivos y entregan propuestas de cambios al integrador. |
| `engine/include/foxium.h`, `engine/src/internal.hpp`, `engine/CMakeLists.txt`, `scripts/build-app.sh` | El integrador coordina firmas, propiedad de memoria, registro de fuentes y bibliotecas necesarias tanto en CMake como en Swift. |
| `tests/WorkspaceChecks.swift`, `engine/tests/unit.cpp`, `engine/tests/check.cpp` | En ramas separadas, añade una función de prueba con nombre propio y una llamada acotada. El integrador conserva todas las llamadas al fusionar. En carpeta común, el integrador es el único editor. |
| `README.md`, esta guía y versiones de documentos | El integrador actualiza el estado tras verificar cada entrega y documenta cualquier migración. |

- Las operaciones geométricas pasan por `Kernel.queue`. Mantén los cálculos costosos fuera del hilo principal. Las vistas previas deben poder cancelarse sin ensuciar el documento.
- Usa mm para longitudes, mm³ para volumen, g para masa, N para fuerza y MPa para tensión. Convierte unidades en un punto identificado y prueba esa conversión.
- Mantén los identificadores de piezas al editar. Para campos persistentes nuevos, prueba la lectura de documentos antiguos y una ida y vuelta JSON. Documenta si una versión anterior no podrá leer una operación nueva.
- `scripts/build-app.sh` incluye `app/*.swift` y compila explícitamente `tests/WorkspaceChecks.swift`. Un archivo de prueba Swift nuevo requiere incorporarlo a la compilación y llamarlo. Las fuentes C++ también requieren registro en CMake.
- Cada rama debe poder compilar antes de fusionarse. Si una conexión de interfaz depende del integrador, entrega la lógica probada y marca la interfaz como pendiente hasta verificar el flujo conectado.

## 5. Pruebas e integración

Ejecuta desde la raíz de cada carpeta. Consulta los [requisitos del Mac](README.md#abrir-o-compilar).

**Motor C++**, cuando se modifica geometría o la API C.

```sh
cmake -S engine -B build/engine -DCMAKE_PREFIX_PATH="$(brew --prefix opencascade)" -DBUILD_TESTING=ON
cmake --build build/engine --parallel
ctest --test-dir build/engine --output-on-failure
```

**Aplicación y regresiones** en cada entrega.

```sh
scripts/build-app.sh --test
```

**Integración completa** con el helper MCP y Codex CLI disponible en el PATH.

```sh
swift build --package-path mcp --scratch-path build/mcp
FOXIUM_TEST_CODEX=1 scripts/build-app.sh --test
codesign --verify --deep --strict --verbose build/Foxium.app
```

El integrador revisa el diff de cada rama y los resultados antes de fusionarla. Tras integrar A, crea la carpeta de D desde la rama integrada con `git worktree add -b fase/chapa ../Foxium-D HEAD`. Para E, F y G usa el mismo patrón cuando estén disponibles sus dependencias. Si el agente entrega un parche en vez de un commit, revisa también los archivos nuevos.

**Prueba manual final**. Abre la app compilada, carga `examples/Transmision.foxium` y trabaja con una copia. Verifica la selección, navegación y simulación. Prueba cada función nueva desde su menú, cancela una edición, aplica otra, deshaz, rehace, guarda y vuelve a abrir. Revisa el PDF, DXF o CSV afectado en un lector independiente cuando esté disponible. Registra cualquier prueba omitida.

## 6. Informe de entrega

Copia esta plantilla en la respuesta del agente. El integrador mantiene una sola lista de estados para evitar ediciones simultáneas del README.

```text
Agente y fase —
Carpeta, rama, base y commit o parche —
Estado — en curso / bloqueado / listo para integrar / verificado
Qué puede hacer el usuario y dónde —
Archivos modificados y nuevos —
Conexiones pendientes en archivos compartidos —
Pruebas ejecutadas, resultados y tolerancias —
Compatibilidad con documentos anteriores —
Limitaciones y pasos para reproducir fallos —
Siguiente tarea desbloqueada —
```
