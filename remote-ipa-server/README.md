# Lopfinder Remote IPA

Serviço simples para publicar uma única IPA assinada e disponibilizar a versão atual ao app Lopfinder.

## Implantação no Render

Crie um Blueprint a partir da raiz deste repositório e use o `render.yaml` incluído. O serviço usa o nome `lopfinder-ipa-rl-2026`, o que normalmente gera `https://lopfinder-ipa-rl-2026.onrender.com`. Se o Render atribuir outro endereço ou o nome já estiver ocupado, atualize `LOPFINDER_REMOTE_API_BASE_URL` em `Feather.xcconfig` para a URL HTTPS efetivamente mostrada no painel Render e gere outra build iOS.

O serviço precisa de armazenamento persistente. O Blueprint define o plano pago `0.5c-512mb` e um disco de 1 GB montado em `/var/data`. Serviços web gratuitos do Render perdem arquivos locais quando reiniciam, hibernam ou são implantados; por isso, não altere este serviço para o plano gratuito se quiser conservar a IPA enviada. O disco e o plano podem gerar cobrança no Render; confira os valores no seu painel antes de confirmar a criação. O limite de upload é 450 MiB para que a versão atual e a nova caibam temporariamente no disco durante a atualização.

Referências oficiais do Render: [Blueprints](https://render.com/docs/blueprint-spec), [discos persistentes](https://render.com/docs/disks), [serviços gratuitos](https://render.com/docs/free), [web services](https://render.com/docs/web-services) e [planos de computação](https://render.com/docs/compute-plans).

No primeiro deploy, o Render pedirá `UPLOAD_TOKEN`. Defina um segredo aleatório com pelo menos 32 caracteres e guarde-o em um gerenciador de senhas. Esse token é usado somente no site para publicar; ele não vai dentro do app. Não o coloque no GitHub.

Abra o endereço HTTPS do serviço, informe o token e envie uma IPA já assinada. A primeira IPA fixa o Bundle ID autorizado; as próximas precisam manter exatamente o mesmo Bundle ID. O servidor rejeita uploads concorrentes, verifica a estrutura ZIP, exige exatamente um app e um perfil, lê nome/versão/Bundle ID do `Info.plist`, confere validade, certificados públicos e compatibilidade do Bundle ID no perfil, calcula SHA-256 e só então publica o arquivo. O servidor não valida criptograficamente a assinatura de código; o iOS ainda precisa aceitar a assinatura durante a instalação. Uploads posteriores não substituem a versão ativa se as validações falharem.

## Uso

- `GET /api/latest` devolve metadados públicos da IPA ativa.
- `GET /api/latest/ipa` devolve a IPA ativa por HTTPS.
- `GET /api/ipa/:sha256` devolve a versão correspondente ao hash solicitado ou `409` se ela deixou de ser a publicação atual; o app consulta o manifesto novamente e tenta o download até três vezes.
- `POST /api/admin/upload` publica uma nova IPA; exige `Authorization: Bearer <UPLOAD_TOKEN>`.
- `GET /healthz` é o health check do Render.

A IPA deve chegar pronta e assinada com um perfil de provisionamento instalável. Este serviço não recebe P12, não armazena chave privada e não reassina aplicativos. O app consulta os certificados públicos permitidos pelo perfil da IPA e valida o SHA-256 antes de importá-la para o fluxo de instalação existente.

## Desenvolvimento local

```sh
cd remote-ipa-server
npm ci
UPLOAD_TOKEN="use-um-segredo-local-com-32-caracteres-ou-mais" DATA_DIR="./data" npm start
```

Depois, abra `http://localhost:10000`. O diretório `data/` está ignorado pelo Git.
