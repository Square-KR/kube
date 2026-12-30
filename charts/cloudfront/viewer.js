function handler(event) {
    var request = event.request;
    var policies = __POLICIES__;
    var host = request.headers.host.value.toLowerCase();
    if (!Object.prototype.hasOwnProperty.call(policies, host)) {
        return {statusCode: 403, statusDescription: 'Forbidden'};
    }
    var site = policies[host];
    var agent = (request.headers['user-agent'] || {value: ''}).value.toLowerCase();
    for (var i = 0; i < site.blocked.length; i++) {
        if (agent.indexOf(site.blocked[i]) !== -1) {
            return {statusCode: 403, statusDescription: 'Forbidden'};
        }
    }
    // 같은 배포의 API 호스트에도 경로 기반 캐시 동작이 적용된다.
    if (request.uri.indexOf('/_next/static/') === 0) {
        if (!site.web) {
            return {statusCode: 404, statusDescription: 'Not Found'};
        }
        if (site.cache) {
            request.cookies = {};
            delete request.headers.authorization;
        }
    }
    request.headers['cf-connecting-ip'] = {value: event.viewer.ip};
    delete request.headers['x-origin-verify'];
    return request;
}
