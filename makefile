include .env

.PHONY: clean-all-images clean-images build-images build-images-server build-images-proxy \
        check-containers-env check-tag-env check-output-dir-env check-uyuni-repo-env \
		ctr-import-images ctr-image-list

EMPTY :=
SPACE := $(EMPTY) $(EMPTY)
COMMA := ,
CONTAINERS_SPACED := $(subst $(COMMA),$(SPACE),$(CONTAINERS))
CONTAINERS_SUFFIXED := $(addsuffix -image,$(CONTAINERS_SPACED))
CONTAINER_DIRS := $(subst $(SPACE),$(COMMA),$(CONTAINERS_SUFFIXED))

IMAGE_PATTERN := localhost/uyuni-local/
BUILD_SCRIPT := ./local-container-builder.sh
CTR_CMD := sudo /var/lib/rancher/rke2/bin/ctr --address /run/k3s/containerd/containerd.sock -n k8s.io

check-containers-env:
	@if [ -z "$(CONTAINERS)" ]; then \
		echo "Error: CONTAINERS variable is empty or not defined in .env"; \
		exit 1; \
	fi
	@echo "CONTAINERS variable is set to: $(CONTAINERS)"
	@echo "Derived container directories: $(CONTAINER_DIRS)"

check-tag-env:
	@if [ -z "$(TAG)" ]; then \
		echo "Error: TAG variable is empty or not defined in .env"; \
		exit 1; \
	fi
	@echo "TAG variable is set to: $(TAG)"

check-output-dir-env:
	@if [ -z "$(OUTPUT_DIR)" ]; then \
		echo "Error: OUTPUT_DIR variable is empty or not defined in .env"; \
		exit 1; \
	fi
	@echo "OUTPUT_DIR variable is set to: $(OUTPUT_DIR)"

check-uyuni-repo-env:
	@if [ -z "$(UYUNI_REPO_PATH)" ]; then \
		echo "Error: UYUNI_REPO_PATH variable is empty or not defined in .env"; \
		exit 1; \
	fi
	@echo "UYUNI_REPO_PATH variable is set to: $(UYUNI_REPO_PATH)"


clean-all-images:
	@echo "Searching for all images matching '$(IMAGE_PATTERN)*'..."
	@images=$$(podman images --filter "reference=$(IMAGE_PATTERN)*" -q); \
	if [ -n "$$images" ]; then \
		echo "Found the following images to remove:"; \
		podman images --filter "reference=$(IMAGE_PATTERN)*"; \
		echo "----------------------------------------"; \
		echo "Removing images..."; \
		podman image rm $$images; \
		echo "----------------------------------------"; \
	else \
		echo "No matching images found."; \
	fi

clean-images: check-containers-env check-tag-env
	@echo "Starting to clean specific images: $(CONTAINERS) with tag $(TAG)..."
	@for img in $$(echo $(CONTAINERS) | tr ',' ' '); do \
		echo "========================================"; \
		echo "Searching for images matching '$(IMAGE_PATTERN)$$img:$(TAG)'..."; \
		target_images=$$(podman images --filter "reference=$(IMAGE_PATTERN)$$img:$(TAG)" -q); \
		if [ -n "$$target_images" ]; then \
			echo "----------------------------------------"; \
			echo "Removing image: $(IMAGE_PATTERN)$$img:$(TAG)..."; \
			podman image rm $(IMAGE_PATTERN)$$img:$(TAG); \
			echo "----------------------------------------"; \
		else \
			echo "No matching images found for $$img:$(TAG)."; \
		fi; \
	done
	@echo "========================================"
	@echo "Finished cleaning specific images."


build-images: check-containers-env check-tag-env check-output-dir-env check-uyuni-repo-env
	$(BUILD_SCRIPT) --containers $(CONTAINER_DIRS) --build --tag $(TAG) --local-repos --out-dir $(OUTPUT_DIR) --repo-root $(UYUNI_REPO_PATH)

build-images-server: check-tag-env check-output-dir-env check-uyuni-repo-env
	$(BUILD_SCRIPT) --server --build --tag $(TAG) --local-repos --out-dir $(OUTPUT_DIR) --repo-root $(UYUNI_REPO_PATH)

build-images-proxy: check-tag-env check-output-dir-env check-uyuni-repo-env
	$(BUILD_SCRIPT) --proxy --build --tag $(TAG) --local-repos --out-dir $(OUTPUT_DIR) --repo-root $(UYUNI_REPO_PATH)


ctr-import-images: check-containers-env check-tag-env check-output-dir-env
	@echo "Importing images: $(CONTAINERS) to k8s from $(OUTPUT_DIR)..."
	@for img in $$(echo $(CONTAINERS) | tr ',' ' '); do \
		echo "========================================"; \
		echo "Removing old image (if exists): $(IMAGE_PATTERN)$$img:$(TAG)..."; \
		$(CTR_CMD) image rm $(IMAGE_PATTERN)$$img:$(TAG) || true; \
		echo "Importing $(OUTPUT_DIR)/$$img.tar..."; \
		$(CTR_CMD) images import $(OUTPUT_DIR)/$$img.tar; \
		echo "Successfully imported $(IMAGE_PATTERN)$$img:$(TAG)."; \
	done

ctr-image-list:
	$(CTR_CMD) images list | grep $(IMAGE_PATTERN)
