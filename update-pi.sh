#!/usr/bin/env zsh
echo "Updating pi-base smolvm"
smolvm machine create --name pi-base-build -s ./Smolfile                                                                            
smolvm machine start --name pi-base-build
smolvm machine exec --name pi-base-build -- pi --version
smolvm machine stop --name pi-base-build
smolvm pack create --from-vm pi-base-build --output ./pi-base
smolvm machine delete --name  pi-base-build --force

echo "Updating docker-base smolvm"
smolvm machine create --name docker-base-build --from "$HOME/smolvm/pi-base.smolmachine" -s ./Smolfile.docker
smolvm machine start --name docker-base-build
smolvm machine exec --name docker-base-build -- docker --version
smolvm machine exec --name docker-base-build -- docker compose version
smolvm machine exec --name docker-base-build -- docker info --format '{{.ServerVersion}}'
smolvm machine stop --name docker-base-build
smolvm pack create --from-vm docker-base-build --output ./docker-base
smolvm machine delete --name  docker-base-build --force
