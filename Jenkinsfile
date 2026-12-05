// -----------------------------------------------------------------------------
// Entrega Continua (CD) - devops-u3-api
// Pipeline declarativo: Checkout -> Pruebas -> SonarQube -> Docker build
//                       -> Snyk (imagen) -> Push DockerHub -> Deploy Kubernetes
//
// Credenciales de Jenkins (Manage Jenkins > Credentials > System > Global):
//   dockerhub-credentials  Username with password  (usuario + access token de DockerHub)  [obligatoria]
//   kubeconfig             Secret file             (kubeconfig del clúster destino)        [obligatoria para Deploy]
//   snyk-token             Secret text             (token API de Snyk)                     [opcional]
//   sonar-token            Secret text             (token de SonarQube local)              [opcional]
// Las etapas opcionales marcan la etapa como UNSTABLE si falta su credencial,
// sin detener la entrega.
// -----------------------------------------------------------------------------
pipeline {
    agent any

    parameters {
        string(name: 'DOCKERHUB_USER', defaultValue: 'DOCKERHUB_USER', description: 'Usuario/organización de DockerHub donde se publica la imagen')
        string(name: 'SONAR_HOST_URL', defaultValue: 'http://sonarqube:9000', description: 'URL de SonarQube accesible desde el agente Jenkins')
        booleanParam(name: 'DEPLOY_TO_K8S', defaultValue: true, description: 'Desplegar en Kubernetes al finalizar')
    }

    environment {
        APP_NAME     = 'devops-u3-app'
        DOCKER_IMAGE = "${params.DOCKERHUB_USER}/devops-u3-app"
        IMAGE_TAG    = "${env.BUILD_NUMBER}"
    }

    options {
        timestamps()
        disableConcurrentBuilds()
        buildDiscarder(logRotator(numToKeepStr: '15'))
        timeout(time: 30, unit: 'MINUTES')
    }

    stages {
        stage('Stage 1: Clonar Repositorio') {
            steps {
                checkout scm
                sh 'git log -1 --pretty=format:"Commit %h - %s (%an)"'
            }
        }

        stage('Stage 2: Pruebas y Verificación Pre-Build') {
            steps {
                dir('app') {
                    sh 'node --version && npm --version'
                    sh 'npm ci --no-audit --no-fund'
                    sh 'npm run lint'
                    sh 'npm test'
                }
            }
            post {
                always {
                    archiveArtifacts artifacts: 'app/coverage/lcov.info', allowEmptyArchive: true
                }
            }
        }

        stage('Stage 2.1: Análisis Estático (SonarQube)') {
            steps {
                catchError(buildResult: 'SUCCESS', stageResult: 'UNSTABLE') {
                    withCredentials([string(credentialsId: 'sonar-token', variable: 'SONAR_TOKEN')]) {
                        // sonarqube-scanner (npm) descarga el scanner oficial con JRE embebido
                        sh '''
                            npx --yes sonarqube-scanner \
                              -Dsonar.host.url="$SONAR_HOST_URL" \
                              -Dsonar.token="$SONAR_TOKEN" \
                              -Dsonar.projectVersion="$IMAGE_TAG"
                        '''
                    }
                }
            }
        }

        stage('Stage 3: Construir Imagen Docker') {
            steps {
                sh '''
                    docker build \
                      --label "org.opencontainers.image.revision=$(git rev-parse HEAD)" \
                      -t "$DOCKER_IMAGE:$IMAGE_TAG" \
                      -t "$DOCKER_IMAGE:latest" .
                    docker image ls "$DOCKER_IMAGE"
                '''
            }
        }

        stage('Stage 4: Auditoría de Seguridad de Imagen (Snyk)') {
            steps {
                catchError(buildResult: 'SUCCESS', stageResult: 'UNSTABLE') {
                    script {
                        if (sh(script: 'command -v snyk', returnStatus: true) != 0) {
                            echo 'Snyk CLI no está instalado en el agente: se omite el escaneo (instale con `npm i -g snyk`).'
                            unstable('Snyk CLI no disponible')
                        } else {
                            withCredentials([string(credentialsId: 'snyk-token', variable: 'SNYK_TOKEN')]) {
                                // returnStatus: registra hallazgos sin romper la entrega (exit 1 = vulnerabilidades)
                                def rc = sh(script: '''
                                    snyk container test "$DOCKER_IMAGE:$IMAGE_TAG" \
                                      --file=Dockerfile \
                                      --severity-threshold=high \
                                      --json-file-output=snyk-container-report.json
                                ''', returnStatus: true)
                                if (rc == 1) {
                                    unstable('Snyk encontró vulnerabilidades de severidad alta o crítica: revise snyk-container-report.json')
                                } else if (rc > 1) {
                                    error("Error ejecutando Snyk (código ${rc})")
                                }
                            }
                        }
                    }
                }
            }
            post {
                always {
                    archiveArtifacts artifacts: 'snyk-container-report.json', allowEmptyArchive: true
                }
            }
        }

        stage('Stage 5: Publicar Imagen en Registro (DockerHub)') {
            steps {
                withCredentials([usernamePassword(credentialsId: 'dockerhub-credentials',
                                                  usernameVariable: 'DOCKERHUB_USERNAME',
                                                  passwordVariable: 'DOCKERHUB_TOKEN')]) {
                    sh '''
                        echo "$DOCKERHUB_TOKEN" | docker login -u "$DOCKERHUB_USERNAME" --password-stdin
                        docker push "$DOCKER_IMAGE:$IMAGE_TAG"
                        docker push "$DOCKER_IMAGE:latest"
                    '''
                }
            }
        }

        stage('Stage 6: Desplegar en Clúster Kubernetes') {
            when {
                expression { return params.DEPLOY_TO_K8S }
            }
            steps {
                withCredentials([file(credentialsId: 'kubeconfig', variable: 'KUBECONFIG')]) {
                    sh '''
                        kubectl version --client
                        kubectl cluster-info

                        # Inyecta la imagen versionada en el manifiesto sin modificar el repositorio
                        sed "s|DOCKERHUB_USER/devops-u3-app:latest|$DOCKER_IMAGE:$IMAGE_TAG|" k8s/deployment.yaml \
                          | kubectl apply -f -
                        kubectl apply -f k8s/service.yaml

                        kubectl annotate deployment/devops-u3-app \
                          kubernetes.io/change-cause="Jenkins build #$IMAGE_TAG" --overwrite

                        kubectl rollout status deployment/devops-u3-app --timeout=180s
                        kubectl get deploy,pods,svc -l app=devops-u3-app -o wide
                    '''
                }
            }
        }
    }

    post {
        always {
            echo 'Limpieza de imágenes temporales y sesión de registro...'
            sh '''
                docker logout || true
                docker rmi "$DOCKER_IMAGE:$IMAGE_TAG" "$DOCKER_IMAGE:latest" || true
                docker image prune -f || true
            '''
        }
        success {
            echo "✅ Entrega completada: ${env.DOCKER_IMAGE}:${env.IMAGE_TAG} desplegada en Kubernetes."
        }
        unstable {
            echo '⚠️ Entrega completada con advertencias (revise SonarQube/Snyk en los artefactos del build).'
        }
        failure {
            echo "❌ El pipeline falló en el build #${env.BUILD_NUMBER}. Revise el log de la etapa en rojo."
        }
    }
}
