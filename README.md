# SecEnv

App de macOS que guarda secretos (API keys, tokens) en el Llavero y permite que agentes de IA los usen a través de MCP sin ver su valor. El agente pide ejecutar un comando, SecEnv inyecta los secretos como variables de entorno y devuelve la salida con los valores redactados.

## Cómo funciona

```
Agente (cliente MCP) ──stdio──> secenv-mcp ──socket Unix──> SecEnv.app ──> zsh -c "comando"
                                                               │
                                                            Llavero
```

`secenv-mcp` solo reenvía solicitudes. La app verifica que quien se conecta sea su propio binario firmado, lee los secretos del Llavero, ejecuta el comando y redacta la salida.

Herramientas MCP:

| Herramienta | Qué hace |
| --- | --- |
| `list_secrets` | Lista nombre y descripción de cada secreto, nunca el valor. |
| `run_with_secrets` | Ejecuta un comando con los secretos indicados. Tiempo máximo: 120 s por defecto, 600 s como tope. |

## Requisitos

- macOS 14 o posterior
- Xcode
- [XcodeGen](https://github.com/yonaskolb/XcodeGen), solo si cambias `project.yml`

## Compilar

```bash
xcodebuild -project SecEnv.xcodeproj -scheme SecEnv -configuration Release -derivedDataPath build build
```

La app queda en `build/Build/Products/Release/SecEnv.app`. Muévela a `/Applications` antes de registrar el servidor MCP, porque el registro guarda la ruta del binario.

Si cambias `project.yml`, regenera el proyecto:

```bash
xcodegen generate
```

## Conectar un agente

La sección **Clientes** de la app muestra el comando y el JSON con la ruta correcta. Con la app en `/Applications`:

```bash
claude mcp add --scope user secenv -- "/Applications/SecEnv.app/Contents/MacOS/secenv-mcp"
```

SecEnv debe estar abierto para que los agentes puedan usar los secretos.

## Seguridad

- **La aprobación viene desactivada por defecto.** Sin ella, los agentes usan los secretos sin preguntar. Se activa en **Clientes**; los secretos marcados como confiables nunca preguntan.
- La redacción cubre el valor literal y su base64 completo, en valores de 4 o más caracteres. No impide que un comando transforme el valor o lo envíe por la red.
- El historial guarda el texto de cada comando, no los valores inyectados. No escribas secretos directamente en un comando.
- **Bloquear todo** deniega cualquier uso hasta desbloquear con Touch ID o la contraseña del Mac.

Los metadatos y el historial se guardan en `~/Library/Application Support/SecEnv` con permisos `600`. Los valores solo viven en el Llavero y este repositorio no los respalda.

## Estructura

```
Sources/App/         App SwiftUI: interfaz, aprobaciones, Llavero y ejecución de comandos
Sources/MCPServer/   Servidor MCP por stdio
Sources/Shared/      Protocolo entre la app y el servidor
scripts/             Generador del ícono
project.yml          Definición del proyecto para XcodeGen
```

## Licencia

[MIT + NO CLAUDE (MITNC-1.0)](LICENSE), con texto tomado de [1CatRT](https://github.com/1CatAI/1CatRT/blob/main/LICENSE). Excluye a Anthropic y sus afiliadas de todo permiso sobre este código.
