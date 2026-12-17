# AWS Emulator (https://github.com/aws/aws-emulator), used by `make run-e2e-emulator`. AWS publishes no image, so this
# installs their x86_64 package, pinned by version and checksum.
#
# To upgrade, pick a version from https://downloads.aws.com/aws-emulator/packages/aws-emulator/LTS/versions.json and drop
# its last component for the file name (1.0.817.1 is 1.0.817-1). Verify the package against its AWS signature
# (https://docs.aws.amazon.com/emulator/latest/userguide/getting-started-linux.html), then update the URL and checksum.

FROM public.ecr.aws/amazonlinux/amazonlinux:2023-minimal
ADD --checksum=sha256:4b99aee95e27d89066f49c9d97557bb0ff9cc83b553dd2a45088995d0b392817 \
    https://downloads.aws.com/aws-emulator/packages/aws-emulator/LTS/aws-emulator-1.0.817-1-x86_64.rpm /tmp/aws-emulator.rpm
RUN rpm -i /tmp/aws-emulator.rpm && rm /tmp/aws-emulator.rpm
# listen on all interfaces inside the container, so Docker can forward the port
ENV EMULATOR_BIND_ADDRESS=0.0.0.0 EMULATOR_TELEMETRY=off
ENTRYPOINT ["aws-emulator"]
