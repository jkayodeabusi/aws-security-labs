# The same three words as on the whiteboard. Without make: run the commands by hand.
deploy:
	terraform -chdir=terraform init && terraform -chdir=terraform apply
benchmark:
	python scripts/lab.py benchmark
destroy:
	python scripts/lab.py cleanup && terraform -chdir=terraform destroy
