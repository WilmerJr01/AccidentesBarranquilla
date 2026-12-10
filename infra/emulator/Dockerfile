FROM scratch AS descarga
ADD https://downloads.aws.com/aws-emulator/packages/aws-emulator/LTS/latest/aws-emulator-x86_64.rpm /aws-emulator.rpm

FROM public.ecr.aws/amazonlinux/amazonlinux:2023-minimal
RUN --mount=type=bind,from=descarga,source=/aws-emulator.rpm,target=/tmp/aws-emulator.rpm \
    rpm -i /tmp/aws-emulator.rpm \
    && mkdir -p /home/emulator && chown 1000 /home/emulator
USER 1000
ENV HOME=/home/emulator EMULATOR_BIND_ADDRESS=0.0.0.0
ENTRYPOINT ["aws-emulator"]