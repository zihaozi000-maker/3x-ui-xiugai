// Package middleware provides HTTP middleware functions for the 3x-ui web panel,
// including domain validation and URL redirection utilities.
package middleware

import (
	"net"
	"net/http"
	"strings"

	"github.com/gin-gonic/gin"
)

// DomainValidatorMiddleware returns a Gin middleware that validates the request domain.
// It extracts the host from the request, strips any port number, and compares it
// against the configured domain. Requests from unauthorized domains are rejected
// with HTTP 403 Forbidden status.
func DomainValidatorMiddleware(domain string) gin.HandlerFunc {
	return func(c *gin.Context) {
		host := c.Request.Host
		if colonIndex := strings.LastIndex(host, ":"); colonIndex != -1 {
			if h, _, err := net.SplitHostPort(c.Request.Host); err == nil {
				host = h
			}
		}

		// 允许直接用 IP 访问(如 https://1.2.3.4:8443/路径)。
		// 场景:CF 的某个边缘 IP 被本地网络干扰时,管理员可用源站 IP 作备用入口进面板,
		// 不受域名/Host 校验阻挡。IP 直连不降低安全性(仍需面板路径+账号密码)。
		if net.ParseIP(host) != nil {
			c.Next()
			return
		}

		if host != domain {
			c.AbortWithStatus(http.StatusForbidden)
			return
		}

		c.Next()
	}
}
