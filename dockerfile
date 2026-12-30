FROM nginx:alpine

RUN rm -rf /usr/share/nginx/html/* \
    && rm -f /var/log/nginx/access.log /var/log/nginx/error.log

COPY ./app/ /usr/share/nginx/html
COPY nginx.conf /etc/nginx/conf.d/default.conf

EXPOSE 80

CMD ["nginx", "-g", "daemon off;"]



